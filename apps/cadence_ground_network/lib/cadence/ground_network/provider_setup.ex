defmodule Cadence.GroundNetwork.ProviderSetup do
  @moduledoc """
  Management of mission providers: the versioned setup an operator authors (which account and grant a
  mission uses, its policy and endpoints), the keyed reads of it, archiving, and the operational
  state a provider check records. Control calls the provider itself (`Cadence.GroundNetwork.Providers`).
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.GroundNetwork.{ProviderAccountGrants, ProviderAccounts}
  alias Cadence.GroundNetwork.ProviderSetup.Contracts.MissionProvider
  alias Cadence.GroundNetwork.ProviderSetup.Contracts.ProviderConfiguration
  alias Cadence.GroundNetwork.ProviderSetup.ProviderRow, as: MissionProviderRow
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.{BulkLookup, JsonDocument}
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Policy
  alias Cadence.Platform.Repo

  @session_connection_keys ~w(hostname endpoints socket_dir socket port database username password parameters ssl socket_options types prepare connect_timeout timeout handshake_timeout ping_timeout after_connect)a

  @spec persist_provider(Scope.t() | binary(), MissionProvider.t()) ::
          {:ok, MissionProvider.t()} | {:error, term()}
  def persist_provider(%Scope{} = current_scope, %MissionProvider{} = provider) do
    with :ok <- authorize_mission_write(current_scope, provider.mission_id) do
      persist_provider(current_scope.organization_id, provider)
    end
  end

  def persist_provider(organization_id, %MissionProvider{} = provider)
      when is_binary(organization_id) do
    with {:ok, scoped_provider} <- put_organization_scope(provider, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(scoped_provider.organization_id, scoped_provider.mission_id),
         :ok <- validate_provider(scoped_provider),
         {:ok, _row} <-
           Repo.insert(MissionProviderRow.changeset(scoped_provider),
             on_conflict: :nothing,
             conflict_target: [:mission_id, :provider_id, :version]
           ) do
      fetch_provider_version(
        scoped_provider.organization_id,
        scoped_provider.mission_id,
        scoped_provider.provider_id,
        scoped_provider.version
      )
    else
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec fetch_provider(binary(), binary(), binary()) ::
          {:ok, MissionProvider.t()} | {:error, term()}
  def fetch_provider(organization_id, mission_id, provider_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(provider_id) do
    case latest_versioned_row(organization_id, mission_id, provider_id) do
      nil -> {:error, :mission_provider_not_found}
      %MissionProviderRow{lifecycle_state: "archived"} -> {:error, :mission_provider_not_found}
      %MissionProviderRow{} = row -> {:ok, MissionProviderRow.to_domain(row)}
    end
  end

  @doc "The provider's operational configuration: its latest active version, ready to call."
  @spec operational_configuration(binary(), binary(), binary()) ::
          {:ok, ProviderConfiguration.t()} | {:error, term()}
  def operational_configuration(organization_id, mission_id, provider_id) do
    with {:ok, provider} <- fetch_provider(organization_id, mission_id, provider_id) do
      {:ok, ProviderConfiguration.new(provider)}
    end
  end

  @doc """
  The `{provider_id, version}` keys among `keys` whose provider has a NEWER archived version (#985):
  archiving adds an archived version while transports keep pinning the older active one. One
  query for the whole batch.
  """
  @spec archived_since(binary(), binary(), [{binary(), pos_integer()}]) :: MapSet.t()
  def archived_since(_organization_id, _mission_id, []), do: MapSet.new()

  def archived_since(organization_id, mission_id, keys) do
    ids = keys |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    latest_archived =
      MissionProviderRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.provider_id in ^ids and row.lifecycle_state == "archived"
      )
      |> group_by([row], row.provider_id)
      |> select([row], {row.provider_id, max(row.version)})
      |> Repo.all()
      |> Map.new()

    keys
    |> Enum.filter(fn {id, version} ->
      case Map.get(latest_archived, id) do
        nil -> false
        archived -> archived > version
      end
    end)
    |> MapSet.new()
  end

  @doc """
  The mission providers still bound to a provider account (`%{mission_id:, provider_id:}`).
  Providers are versioned; only each provider's latest version says whether it is still active
  (archiving writes a new, archived version).
  """
  @spec active_for_account(binary(), binary()) :: [map()]
  def active_for_account(organization_id, provider_account_id) do
    latest =
      from(p in MissionProviderRow,
        where: p.organization_id == ^organization_id,
        group_by: [p.mission_id, p.provider_id],
        select: %{mission_id: p.mission_id, provider_id: p.provider_id, version: max(p.version)}
      )

    MissionProviderRow
    |> join(:inner, [p], l in subquery(latest),
      on:
        p.mission_id == l.mission_id and p.provider_id == l.provider_id and p.version == l.version
    )
    |> where(
      [p],
      p.organization_id == ^organization_id and p.provider_account_id == ^provider_account_id and
        p.lifecycle_state != "archived"
    )
    |> select([p], %{mission_id: p.mission_id, provider_id: p.provider_id})
    |> Repo.all()
  end

  @doc "Checks the current provider before using a pinned version for a remote operation."
  def check_not_archived(organization_id, mission_id, provider_id) do
    case latest_versioned_row(organization_id, mission_id, provider_id) do
      %MissionProviderRow{lifecycle_state: "archived"} -> {:error, :mission_provider_archived}
      _row -> :ok
    end
  end

  @doc "Serializes archive with reservation admission and contact start in the caller's transaction."
  def lock_archive(organization_id, mission_id, provider_id, mode) do
    sql =
      case mode do
        :shared -> "SELECT pg_advisory_xact_lock_shared(hashtextextended($1, 0))"
        :exclusive -> "SELECT pg_advisory_xact_lock(hashtextextended($1, 0))"
      end

    Repo.query!(sql, [archive_lock_key(organization_id, mission_id, provider_id)])
    :ok
  end

  @doc """
  Guards runtime startup on a separate PostgreSQL session. The runtime's supervised children
  read through the Repo during startup, so the caller must leave its Repo connection available.
  """
  def with_runtime_start(organization_id, mission_id, provider_id, start) do
    key = archive_lock_key(organization_id, mission_id, provider_id)

    with :ok <- check_not_archived(organization_id, mission_id, provider_id),
         {:ok, session} <- Postgrex.start_link(archive_session_options()) do
      try do
        Postgrex.query!(session, "SELECT pg_advisory_lock_shared(hashtextextended($1, 0))", [key])

        with :ok <- check_not_archived(organization_id, mission_id, provider_id) do
          start.()
        end
      after
        if Process.alive?(session), do: GenServer.stop(session, :normal)
      end
    end
  end

  defp archive_lock_key(organization_id, mission_id, provider_id),
    do: "mission_provider_archive:#{organization_id}:#{mission_id}:#{provider_id}"

  defp archive_session_options do
    Repo.config()
    |> Keyword.take(@session_connection_keys)
    |> Keyword.merge(backoff_type: :stop, max_restarts: 0, pool_size: 1)
  end

  @doc "Excludes rows bound to a mission provider whose latest version is archived."
  def exclude_archived(query, organization_id) do
    latest =
      from(row in MissionProviderRow,
        where: row.organization_id == ^organization_id,
        distinct: [row.mission_id, row.provider_id],
        order_by: [desc: row.version],
        select: %{
          mission_id: row.mission_id,
          provider_id: row.provider_id,
          state: row.lifecycle_state
        }
      )

    from(row in query,
      as: :provider_consumer,
      where:
        not exists(
          from(provider in subquery(latest),
            where:
              provider.state == "archived" and
                provider.mission_id == parent_as(:provider_consumer).mission_id and
                provider.provider_id == parent_as(:provider_consumer).provider_id
          )
        )
    )
  end

  @spec fetch_provider_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, MissionProvider.t()} | {:error, term()}
  def fetch_provider_version(organization_id, mission_id, provider_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(provider_id) and
             is_integer(version) and version > 0 do
    case Repo.get_by(MissionProviderRow,
           organization_id: organization_id,
           mission_id: mission_id,
           provider_id: provider_id,
           version: version
         ) do
      nil -> {:error, :mission_provider_not_found}
      %MissionProviderRow{} = row -> {:ok, MissionProviderRow.to_domain(row)}
    end
  end

  @doc "Exact mission provider versions keyed by `{id, version}`."
  def fetch_provider_versions(organization_id, mission_id, keys) do
    MissionProviderRow
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> BulkLookup.by_version(:provider_id, keys)
    |> Map.new(&{{&1.provider_id, &1.version}, MissionProviderRow.to_domain(&1)})
  end

  @spec list_providers(binary(), binary()) :: [MissionProvider.t()]
  def list_providers(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    MissionProviderRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> order_by([row], asc: row.provider_id, desc: row.version)
    |> Repo.all()
    |> Enum.reduce(%{}, fn row, acc -> Map.put_new(acc, row.provider_id, row) end)
    |> Map.values()
    |> Enum.reject(&(&1.lifecycle_state == "archived"))
    |> Enum.map(&MissionProviderRow.to_domain/1)
    |> Enum.sort_by(&String.downcase(&1.display_name))
  end

  @spec list_provider_versions(binary(), binary(), binary()) :: [MissionProvider.t()]
  def list_provider_versions(organization_id, mission_id, provider_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(provider_id) do
    MissionProviderRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.provider_id == ^provider_id
    )
    |> order_by([row], desc: row.version)
    |> Repo.all()
    |> Enum.map(&MissionProviderRow.to_domain/1)
  end

  @spec version_provider(binary(), binary(), binary(), map()) ::
          {:ok, MissionProvider.t()} | {:error, term()}
  def version_provider(organization_id, mission_id, provider_id, attrs)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(provider_id) and
             is_map(attrs) do
    Repo.transact(fn ->
      :ok = lock_archive(organization_id, mission_id, provider_id, :exclusive)

      with {:ok, provider} <- fetch_provider(organization_id, mission_id, provider_id),
           {:ok, next_provider} <- build_next_version(provider, attrs) do
        persist_provider(organization_id, next_provider)
      end
    end)
  end

  @spec archive_provider(Scope.t() | binary(), binary(), binary(), binary() | nil) ::
          {:ok, MissionProvider.t()} | {:error, term()}
  def archive_provider(scope_or_organization_id, mission_id, provider_id, reason \\ nil)

  def archive_provider(%Scope{} = current_scope, mission_id, provider_id, reason) do
    with :ok <- authorize_mission_write(current_scope, mission_id) do
      archive_provider(current_scope.organization_id, mission_id, provider_id, reason)
    end
  end

  def archive_provider(organization_id, mission_id, provider_id, reason)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(provider_id) do
    Repo.transact(fn ->
      :ok = lock_archive(organization_id, mission_id, provider_id, :exclusive)

      with {:ok, %MissionProvider{} = provider} <-
             fetch_provider(organization_id, mission_id, provider_id) do
        archived = %MissionProvider{
          provider
          | version: provider.version + 1,
            lifecycle_state: :archived,
            metadata:
              provider.metadata
              |> Map.put("archived_at", DateTime.utc_now() |> DateTime.to_iso8601())
              |> then(
                &if(is_binary(reason), do: Map.put(&1, "archived_reason", reason), else: &1)
              )
        }

        persist_provider(organization_id, archived)
      end
    end)
  end

  @doc false
  @spec update_operational_state(MissionProvider.t(), map()) ::
          {:ok, MissionProvider.t()} | {:error, term()}
  def update_operational_state(%MissionProvider{} = provider, attrs) when is_map(attrs) do
    updates =
      attrs
      |> Map.take([
        :capabilities_document,
        :inventory_sync_document,
        :last_validated_at,
        :last_synced_at,
        :metadata
      ])
      |> encode_document_updates()
      |> Map.to_list()
      |> Keyword.put(:updated_at, DateTime.utc_now())

    case exact_row_query(provider) |> Repo.update_all(set: updates) do
      {1, _rows} ->
        fetch_provider_version(
          provider.organization_id,
          provider.mission_id,
          provider.provider_id,
          provider.version
        )

      {0, _rows} ->
        {:error, :mission_provider_not_found}
    end
  end

  defp latest_versioned_row(organization_id, mission_id, provider_id) do
    MissionProviderRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.provider_id == ^provider_id
    )
    |> order_by([row], desc: row.version)
    |> limit(1)
    |> Repo.one()
  end

  defp exact_row_query(provider) do
    MissionProviderRow
    |> where(
      [row],
      row.organization_id == ^provider.organization_id and row.mission_id == ^provider.mission_id and
        row.provider_id == ^provider.provider_id and row.version == ^provider.version
    )
  end

  defp build_next_version(%MissionProvider{} = provider, attrs) do
    provider_type = value(attrs, :provider_type, provider.provider_type)
    normalized_provider_type = normalize_type(provider_type)

    {:ok,
     MissionProvider.new(%{
       provider_id: provider.provider_id,
       organization_id: provider.organization_id,
       mission_id: provider.mission_id,
       version: provider.version + 1,
       lifecycle_state: :active,
       display_name: value(attrs, :display_name, provider.display_name),
       provider_type: normalized_provider_type,
       client_key:
         value(attrs, :client_key, MissionProvider.client_for(normalized_provider_type)),
       base_url: value(attrs, :base_url, provider.base_url),
       credential_ref: value(attrs, :credential_ref, provider.credential_ref),
       environment_ref: value(attrs, :environment_ref, provider.environment_ref),
       capabilities_document: %{},
       inventory_sync_document: %{},
       provider_account_id: provider.provider_account_id,
       provider_account_version: provider.provider_account_version,
       provider_account_grant_id: provider.provider_account_grant_id,
       provider_account_grant_version: provider.provider_account_grant_version,
       delivery_policy_document:
         value(attrs, :delivery_policy_document, provider.delivery_policy_document),
       spacecraft_mappings_document:
         value(attrs, :spacecraft_mappings_document, provider.spacecraft_mappings_document),
       enabled_service_profile_refs:
         value(attrs, :enabled_service_profile_refs, provider.enabled_service_profile_refs),
       enabled_delivery_profile_refs:
         value(attrs, :enabled_delivery_profile_refs, provider.enabled_delivery_profile_refs),
       permitted_resource_refs:
         value(attrs, :permitted_resource_refs, provider.permitted_resource_refs),
       preferred_transport_refs:
         value(attrs, :preferred_transport_refs, provider.preferred_transport_refs),
       scheduling_policy_document:
         value(attrs, :scheduling_policy_document, provider.scheduling_policy_document),
       fallback_policy_document:
         value(attrs, :fallback_policy_document, provider.fallback_policy_document),
       metadata: Map.merge(provider.metadata, value(attrs, :metadata, %{}))
     })}
  rescue
    error in ArgumentError -> {:error, {:invalid_mission_provider, error.message}}
  end

  defp validate_provider(%MissionProvider{} = provider) do
    with :ok <- validate_base_url(provider.base_url),
         true <- provider.client_key == MissionProvider.client_for(provider.provider_type),
         true <- is_map(provider.capabilities_document),
         true <- is_map(provider.inventory_sync_document),
         true <- is_map(provider.metadata),
         :ok <- validate_account_binding(provider) do
      :ok
    else
      false -> {:error, :invalid_mission_provider}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_account_binding(%MissionProvider{provider_account_id: nil}), do: :ok

  # An archived version retires the Provider and binds nothing new, so it needn't re-prove a live
  # grant: a revoked grant is the main reason to archive one. Bookings keep their pinned version.
  defp validate_account_binding(%MissionProvider{lifecycle_state: :archived}), do: :ok

  defp validate_account_binding(%MissionProvider{} = provider) do
    with {:ok, account_version} <-
           ProviderAccounts.fetch_version(
             provider.organization_id,
             provider.provider_account_id,
             provider.provider_account_version
           ),
         {:ok, grant} <-
           ProviderAccountGrants.validate_binding(
             provider.organization_id,
             provider.mission_id,
             provider.provider_account_id,
             provider.provider_account_version,
             provider.provider_account_grant_id,
             provider.provider_account_grant_version
           ),
         true <- account_version.provider_type == provider.provider_type,
         true <- account_version.client_key == provider.client_key,
         true <- account_version.base_url == provider.base_url,
         true <- account_version.environment_ref == provider.environment_ref,
         true <- account_version.credential_ref == provider.credential_ref,
         :ok <- validate_permitted_resources(provider, grant, account_version) do
      :ok
    else
      false -> {:error, :mission_provider_account_configuration_mismatch}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_permitted_resources(provider, grant, account_version) do
    allowed =
      Map.get(grant.restrictions, "allowed_stations") ||
        Map.get(account_version.guardrails, "allowed_stations")

    cond do
      is_nil(allowed) ->
        :ok

      MapSet.subset?(MapSet.new(provider.permitted_resource_refs), MapSet.new(allowed)) ->
        :ok

      true ->
        {:error, :mission_provider_widens_account_guardrails}
    end
  end

  defp validate_base_url(base_url) do
    case URI.parse(base_url) do
      %URI{scheme: scheme, host: host}
      when scheme in ["http", "https"] and is_binary(host) and host != "" ->
        :ok

      _other ->
        {:error, :invalid_provider_base_url}
    end
  end

  defp put_organization_scope(%MissionProvider{organization_id: nil} = provider, organization_id),
    do: {:ok, %MissionProvider{provider | organization_id: organization_id}}

  defp put_organization_scope(
         %MissionProvider{organization_id: organization_id} = provider,
         organization_id
       ),
       do: {:ok, provider}

  defp put_organization_scope(%MissionProvider{} = provider, organization_id) do
    {:error,
     {:organization_mission_mismatch, provider.organization_id, organization_id,
      provider.mission_id}}
  end

  defp encode_document_updates(attrs) do
    attrs
    |> maybe_encode(:capabilities_document)
    |> maybe_encode(:inventory_sync_document)
    |> maybe_encode(:metadata)
  end

  defp maybe_encode(attrs, key) do
    case Map.fetch(attrs, key) do
      {:ok, value} -> Map.put(attrs, key, JsonDocument.wrap_value(value))
      :error -> attrs
    end
  end

  defp normalize_type(type) when type in [:simulator], do: type

  defp normalize_type(type) when is_binary(type) do
    Enum.find(MissionProvider.provider_types(), &(Atom.to_string(&1) == type)) ||
      raise ArgumentError, "unsupported provider_type: #{inspect(type)}"
  end

  defp normalize_type(type),
    do: raise(ArgumentError, "unsupported provider_type: #{inspect(type)}")

  defp value(attrs, key, default),
    do: Map.get(attrs, key, Map.get(attrs, Atom.to_string(key), default))

  defp authorize_mission_write(current_scope, mission_id) do
    Policy.authorize(current_scope, :manage_mission, %{
      organization_id: current_scope.organization_id,
      mission_id: mission_id
    })
  end
end
