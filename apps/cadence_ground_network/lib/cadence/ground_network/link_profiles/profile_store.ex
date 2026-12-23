defmodule Cadence.GroundNetwork.LinkProfiles.ProfileStore do
  @moduledoc """
  Persists and versions provider and transport profiles.
  """

  import Cadence.GroundNetwork.Comms.ListenClaims.Columns, only: [claim_configuration: 1]
  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.GroundNetwork.Comms.ListenClaims
  alias Cadence.GroundNetwork.LinkProfiles.PathTemplateStore.VersionedReferences

  alias Cadence.GroundNetwork.LinkProfiles.ProfileStore.{
    ListenAllowlist,
    ProviderProfileRow,
    TransportProfileRow,
    Versions
  }

  alias Cadence.GroundNetwork.LinkProfiles.Contracts.{ProviderProfile, TransportProfile}
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Missions

  alias Cadence.Platform.{BulkInsert, BulkLookup}
  alias Cadence.Platform.Repo

  @spec persist_provider_profile(binary(), ProviderProfile.t(), keyword()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def persist_provider_profile(organization_id, %ProviderProfile{} = provider_profile, opts \\ [])
      when is_binary(organization_id) do
    # SAFETY: a listen host:port is one mission's (ListenClaims), and a listening profile names
    # the peers it accepts (#990, DECISIONS #115); both fail closed at save.
    with :ok <- ListenAllowlist.check(provider_profile, organization_id) do
      ListenClaims.guard(
        provider_profile.mission_id,
        claimed_configuration(provider_profile),
        fn ->
          persist_scoped_provider_profile(organization_id, provider_profile)
        end,
        listen_claim_owner(provider_profile, opts[:projecting_transport])
      )
    end
  end

  defp persist_scoped_provider_profile(organization_id, provider_profile) do
    with {:ok, scoped_provider_profile} <-
           put_organization_scope(provider_profile, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(
             scoped_provider_profile.organization_id,
             scoped_provider_profile.mission_id
           ),
         {:ok, _row} <-
           Repo.insert(ProviderProfileRow.changeset(scoped_provider_profile),
             on_conflict: :nothing,
             conflict_target: [:mission_id, :provider_profile_id, :version]
           ) do
      fetch_provider_profile_version(
        scoped_provider_profile.organization_id,
        scoped_provider_profile.mission_id,
        scoped_provider_profile.provider_profile_id,
        scoped_provider_profile.version
      )
    else
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Stores the materialized profiles of a batched transport run (QA-13401) in one statement: new
  profiles, version 1 or the next version. The caller holds the ports' locks and has checked the
  claims and the listen allowlist for each (`ListenClaims.admit/4`, `ListenAllowlist`), as
  `persist_provider_profile/3` does one by one.
  """
  @spec insert_materialized(binary(), [ProviderProfile.t()]) :: :ok | {:error, term()}
  def insert_materialized(_organization_id, []), do: :ok

  def insert_materialized(organization_id, profiles) when is_binary(organization_id) do
    with {:ok, scoped} <- scope_all(profiles, organization_id),
         {:ok, count} <-
           BulkInsert.changesets(
             ProviderProfileRow,
             Enum.map(scoped, &ProviderProfileRow.changeset/1),
             arrays: true,
             on_conflict: :nothing,
             conflict_target: [:mission_id, :provider_profile_id, :version]
           ),
         true <- count == length(scoped) do
      :ok
    else
      false -> {:error, :provider_profile_version_conflict}
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  # One statement: the latest version of each named profile that is not already deleted and was
  # materialized from the transport that owns it, as a `deleted` version. `eligible` counts what
  # should be written and `written` what was (a conflicting version number writes nothing).
  @retire_sql """
  WITH owner AS (
    SELECT * FROM unnest($3::text[], $4::text[]) AS owner(provider_profile_id, transport_id)
  ),
  latest AS (
    SELECT DISTINCT ON (profile.provider_profile_id) profile.*
    FROM ground_network.contact_provider_profiles AS profile
    WHERE profile.organization_id = $1 AND profile.mission_id = $2
      AND profile.provider_profile_id IN (SELECT provider_profile_id FROM owner)
    ORDER BY profile.provider_profile_id, profile.version DESC
  ),
  eligible AS (
    SELECT latest.*
    FROM latest
    JOIN owner USING (provider_profile_id)
    WHERE latest.lifecycle_state <> 'deleted'
      AND latest.metadata -> 'value' ->> 'materialized_from_transport_id' = owner.transport_id
  ),
  written AS (
    INSERT INTO ground_network.contact_provider_profiles
      (provider_profile_id, organization_id, mission_id, version, lifecycle_state, adapter_key,
       configuration, metadata, inserted_at)
    SELECT provider_profile_id, organization_id, mission_id, version + 1, 'deleted', adapter_key,
           configuration,
           jsonb_set(
             metadata,
             '{value}',
             COALESCE(metadata -> 'value', '{}'::jsonb) || jsonb_build_object('deleted_at', $5::text)
           ),
           (clock_timestamp() AT TIME ZONE 'UTC')
    FROM eligible
    ON CONFLICT (mission_id, provider_profile_id, version) DO NOTHING
    RETURNING 1
  )
  SELECT (SELECT count(*) FROM eligible), (SELECT count(*) FROM written)
  """

  @doc """
  Retires the materialized profiles `profile_ids` of a batched run's archived transports: a
  `:deleted` version each, in one read and one statement. `owners` maps a profile id to the
  transport it was materialized from; a profile whose metadata names another transport is left
  alone, as `delete_provider_profile/4` is only called for the transport's own.
  """
  @spec retire_materialized(binary(), binary(), %{binary() => binary()}) ::
          :ok | {:error, term()}
  def retire_materialized(_organization_id, _mission_id, owners) when map_size(owners) == 0,
    do: :ok

  def retire_materialized(organization_id, mission_id, owners) do
    # The tombstone is its profile's latest version with a new number, state and time, so the
    # database copies the row; the run neither reads the profile's documents back nor encodes
    # them in again.
    {ids, transport_ids} = owners |> Enum.to_list() |> Enum.unzip()
    deleted_at = DateTime.to_iso8601(DateTime.utc_now())

    %{rows: [[eligible, written]]} =
      Repo.query!(@retire_sql, [organization_id, mission_id, ids, transport_ids, deleted_at],
        source: "contact_provider_profiles"
      )

    if eligible == written, do: :ok, else: {:error, :provider_profile_version_conflict}
  end

  defp scope_all(profiles, organization_id) do
    Enum.reduce_while(profiles, {:ok, []}, fn profile, {:ok, scoped} ->
      case put_organization_scope(profile, organization_id) do
        {:ok, profile} -> {:cont, {:ok, [profile | scoped]}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> then(fn
      {:ok, scoped} -> {:ok, Enum.reverse(scoped)}
      error -> error
    end)
  end

  @spec persist_provider_profile(ProviderProfile.t()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def persist_provider_profile(%ProviderProfile{} = provider_profile) do
    with :ok <- listen_allowlist(provider_profile) do
      ListenClaims.guard(
        provider_profile.mission_id,
        claimed_configuration(provider_profile),
        fn ->
          insert_provider_profile(provider_profile)
        end,
        {:profile, provider_profile.provider_profile_id}
      )
    end
  end

  @doc "Whether an active listen-mode TCP provider profile names a usable allowlist (#990)."
  defdelegate listen_allowlist(profile), to: ListenAllowlist, as: :check

  # Only an active profile claims its listen endpoint; a tombstone releases it.
  defp claimed_configuration(%ProviderProfile{lifecycle_state: :active, configuration: config}),
    do: config

  defp claimed_configuration(%ProviderProfile{}), do: nil

  defp listen_claim_owner(%{metadata: %{"materialized_from_transport_id" => id}}, id)
       when is_binary(id),
       do: {:transport, id}

  defp listen_claim_owner(profile, _projection), do: {:profile, profile.provider_profile_id}

  defp insert_provider_profile(provider_profile) do
    case Repo.insert(ProviderProfileRow.changeset(provider_profile),
           on_conflict: :nothing,
           conflict_target: [:mission_id, :provider_profile_id, :version]
         ) do
      {:ok, %ProviderProfileRow{}} ->
        fetch_provider_profile_version(
          provider_profile.mission_id,
          provider_profile.provider_profile_id,
          provider_profile.version
        )

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec fetch_provider_profile(binary(), binary()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def fetch_provider_profile(mission_id, provider_profile_id)
      when is_binary(mission_id) and is_binary(provider_profile_id) do
    case latest_versioned_row(
           ProviderProfileRow,
           mission_id,
           :provider_profile_id,
           provider_profile_id
         ) do
      nil ->
        {:error, :contact_provider_profile_not_found}

      %ProviderProfileRow{lifecycle_state: "deleted"} ->
        {:error, :contact_provider_profile_not_found}

      %ProviderProfileRow{} = row ->
        {:ok, ProviderProfileRow.to_domain(row)}
    end
  end

  @spec fetch_provider_profile(binary(), binary(), binary()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def fetch_provider_profile(organization_id, mission_id, provider_profile_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_profile_id) do
    case latest_versioned_row(
           ProviderProfileRow,
           organization_id,
           mission_id,
           :provider_profile_id,
           provider_profile_id
         ) do
      nil ->
        {:error, :contact_provider_profile_not_found}

      %ProviderProfileRow{lifecycle_state: "deleted"} ->
        {:error, :contact_provider_profile_not_found}

      %ProviderProfileRow{} = row ->
        {:ok, ProviderProfileRow.to_domain(row)}
    end
  end

  @spec fetch_provider_profile_version(binary(), binary(), pos_integer()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def fetch_provider_profile_version(mission_id, provider_profile_id, version)
      when is_binary(mission_id) and is_binary(provider_profile_id) and is_integer(version) and
             version > 0 do
    case Repo.get_by(ProviderProfileRow,
           mission_id: mission_id,
           provider_profile_id: provider_profile_id,
           version: version
         ) do
      nil -> {:error, :contact_provider_profile_not_found}
      %ProviderProfileRow{} = row -> {:ok, ProviderProfileRow.to_domain(row)}
    end
  end

  @spec fetch_provider_profile_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def fetch_provider_profile_version(organization_id, mission_id, provider_profile_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_profile_id) and is_integer(version) and version > 0 do
    case Repo.get_by(ProviderProfileRow,
           organization_id: organization_id,
           mission_id: mission_id,
           provider_profile_id: provider_profile_id,
           version: version
         ) do
      nil -> {:error, :contact_provider_profile_not_found}
      %ProviderProfileRow{} = row -> {:ok, ProviderProfileRow.to_domain(row)}
    end
  end

  @doc "Latest non-deleted mission provider profiles keyed by their IDs."
  def fetch_provider_profiles(organization_id, mission_id, ids) do
    ProviderProfileRow
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> distinct([row], row.provider_profile_id)
    |> order_by([row], desc: row.version)
    |> BulkLookup.by_id(:provider_profile_id, ids)
    |> Enum.reject(&(&1.lifecycle_state == "deleted"))
    |> Map.new(&{&1.provider_profile_id, ProviderProfileRow.to_domain(&1)})
  end

  @doc false
  def load_provider_refs(org, mission, refs) do
    keys = Enum.map(refs, &VersionedReferences.key(&1, "provider_profile_id"))

    ProviderProfileRow
    |> VersionedReferences.in_scope(org, mission)
    |> VersionedReferences.load(
      :provider_profile_id,
      keys,
      Enum.map(keys, &elem(&1, 0)),
      &ProviderProfileRow.to_domain/1
    )
  end

  @doc false
  def load_transport_refs(org, mission, refs) do
    keys = Enum.map(refs, &VersionedReferences.key(&1, "transport_profile_id"))
    latest = for {id, nil} <- keys, do: id

    TransportProfileRow
    |> VersionedReferences.in_scope(org, mission)
    |> VersionedReferences.load(
      :transport_profile_id,
      keys,
      latest,
      &TransportProfileRow.to_domain/1
    )
  end

  @spec list_provider_profile_versions(binary(), binary(), binary()) :: [ProviderProfile.t()]
  def list_provider_profile_versions(organization_id, mission_id, provider_profile_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_profile_id) do
    ProviderProfileRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.provider_profile_id == ^provider_profile_id
    )
    |> order_by([row], desc: row.version)
    |> Repo.all()
    |> Enum.map(&ProviderProfileRow.to_domain/1)
  end

  @doc """
  Provider profiles (any organization) that mention the listen ports, each at its latest
  version, for the node-wide listener claims check.
  """
  @spec latest_provider_profiles_on_ports([pos_integer()]) :: [map()]
  def latest_provider_profiles_on_ports(ports) when is_list(ports) do
    port_text = Enum.map(ports, &Integer.to_string/1)

    candidates =
      from(row in ProviderProfileRow,
        where: fragment("?->'value'->>'port'", row.configuration) in ^port_text,
        select: %{mission_id: row.mission_id, provider_profile_id: row.provider_profile_id},
        distinct: true
      )

    from(row in ProviderProfileRow,
      join: candidate in subquery(candidates),
      on:
        candidate.mission_id == row.mission_id and
          candidate.provider_profile_id == row.provider_profile_id,
      distinct: [row.mission_id, row.provider_profile_id],
      order_by: [row.mission_id, row.provider_profile_id, desc: row.version],
      select: %{
        mission_id: row.mission_id,
        owner_id: row.provider_profile_id,
        lifecycle_state: row.lifecycle_state,
        configuration: claim_configuration(row.configuration),
        materialized_transport:
          fragment("?->'value'->>'materialized_from_transport_id'", row.metadata)
      }
    )
    |> Repo.all()
    |> Enum.map(&%{&1 | configuration: JsonDocument.unwrap_value(&1.configuration)})
  end

  @spec version_provider_profile(binary(), binary(), binary(), map()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def version_provider_profile(organization_id, mission_id, provider_profile_id, attrs)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_profile_id) and is_map(attrs) do
    with {:ok, %ProviderProfile{} = current_provider_profile} <-
           fetch_provider_profile(organization_id, mission_id, provider_profile_id),
         {:ok, %ProviderProfile{} = next_provider_profile} <-
           Versions.next_provider_profile(current_provider_profile, attrs) do
      persist_provider_profile(organization_id, next_provider_profile)
    end
  end

  @spec delete_provider_profile(binary(), binary(), binary(), map()) ::
          {:ok, ProviderProfile.t()} | {:error, term()}
  def delete_provider_profile(
        organization_id,
        mission_id,
        provider_profile_id,
        metadata_patch \\ %{}
      )
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_profile_id) and is_map(metadata_patch) do
    with {:ok, %ProviderProfile{} = current_provider_profile} <-
           fetch_provider_profile(organization_id, mission_id, provider_profile_id) do
      tombstone =
        %ProviderProfile{
          current_provider_profile
          | version: current_provider_profile.version + 1,
            lifecycle_state: :deleted,
            metadata:
              current_provider_profile.metadata
              |> Map.merge(metadata_patch)
              |> Map.put("deleted_at", DateTime.utc_now())
        }

      persist_provider_profile(organization_id, tombstone)
    end
  end

  @spec persist_transport_profile(binary(), TransportProfile.t()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def persist_transport_profile(organization_id, %TransportProfile{} = transport_profile)
      when is_binary(organization_id) do
    with {:ok, scoped_transport_profile} <-
           put_organization_scope(transport_profile, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(
             scoped_transport_profile.organization_id,
             scoped_transport_profile.mission_id
           ),
         {:ok, _row} <-
           Repo.insert(TransportProfileRow.changeset(scoped_transport_profile),
             on_conflict: :nothing,
             conflict_target: [:mission_id, :transport_profile_id, :version]
           ) do
      fetch_transport_profile_version(
        scoped_transport_profile.organization_id,
        scoped_transport_profile.mission_id,
        scoped_transport_profile.transport_profile_id,
        scoped_transport_profile.version
      )
    else
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  @spec persist_transport_profile(TransportProfile.t()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def persist_transport_profile(%TransportProfile{} = transport_profile) do
    case Repo.insert(TransportProfileRow.changeset(transport_profile),
           on_conflict: :nothing,
           conflict_target: [:mission_id, :transport_profile_id, :version]
         ) do
      {:ok, %TransportProfileRow{}} ->
        fetch_transport_profile_version(
          transport_profile.mission_id,
          transport_profile.transport_profile_id,
          transport_profile.version
        )

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc false
  def persist_route_gateways(profiles) do
    BulkInsert.changesets(
      TransportProfileRow,
      Stream.map(profiles, &TransportProfileRow.changeset/1),
      on_conflict: :nothing,
      conflict_target: [:mission_id, :transport_profile_id, :version]
    )
  end

  @spec fetch_transport_profile(binary(), binary()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def fetch_transport_profile(mission_id, transport_profile_id)
      when is_binary(mission_id) and is_binary(transport_profile_id) do
    case latest_versioned_row(
           TransportProfileRow,
           mission_id,
           :transport_profile_id,
           transport_profile_id
         ) do
      nil ->
        {:error, :contact_transport_profile_not_found}

      %TransportProfileRow{lifecycle_state: "deleted"} ->
        {:error, :contact_transport_profile_not_found}

      %TransportProfileRow{} = row ->
        {:ok, TransportProfileRow.to_domain(row)}
    end
  end

  @spec fetch_transport_profile(binary(), binary(), binary()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def fetch_transport_profile(organization_id, mission_id, transport_profile_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(transport_profile_id) do
    case latest_versioned_row(
           TransportProfileRow,
           organization_id,
           mission_id,
           :transport_profile_id,
           transport_profile_id
         ) do
      nil ->
        {:error, :contact_transport_profile_not_found}

      %TransportProfileRow{lifecycle_state: "deleted"} ->
        {:error, :contact_transport_profile_not_found}

      %TransportProfileRow{} = row ->
        {:ok, TransportProfileRow.to_domain(row)}
    end
  end

  @spec fetch_transport_profile_version(binary(), binary(), pos_integer()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def fetch_transport_profile_version(mission_id, transport_profile_id, version)
      when is_binary(mission_id) and is_binary(transport_profile_id) and is_integer(version) and
             version > 0 do
    case Repo.get_by(TransportProfileRow,
           mission_id: mission_id,
           transport_profile_id: transport_profile_id,
           version: version
         ) do
      nil -> {:error, :contact_transport_profile_not_found}
      %TransportProfileRow{} = row -> {:ok, TransportProfileRow.to_domain(row)}
    end
  end

  @spec fetch_transport_profile_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def fetch_transport_profile_version(organization_id, mission_id, transport_profile_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(transport_profile_id) and is_integer(version) and version > 0 do
    case Repo.get_by(TransportProfileRow,
           organization_id: organization_id,
           mission_id: mission_id,
           transport_profile_id: transport_profile_id,
           version: version
         ) do
      nil -> {:error, :contact_transport_profile_not_found}
      %TransportProfileRow{} = row -> {:ok, TransportProfileRow.to_domain(row)}
    end
  end

  @spec list_transport_profiles(binary(), binary()) :: [TransportProfile.t()]
  def list_transport_profiles(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    TransportProfileRow
    |> latest_versioned_rows(organization_id, mission_id, :transport_profile_id)
    |> Enum.reject(&(&1.lifecycle_state == "deleted"))
    |> Enum.map(&TransportProfileRow.to_domain/1)
  end

  @spec list_transport_profile_versions(binary(), binary(), binary()) :: [TransportProfile.t()]
  def list_transport_profile_versions(organization_id, mission_id, transport_profile_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(transport_profile_id) do
    TransportProfileRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.transport_profile_id == ^transport_profile_id
    )
    |> order_by([row], desc: row.version)
    |> Repo.all()
    |> Enum.map(&TransportProfileRow.to_domain/1)
  end

  @spec version_transport_profile(binary(), binary(), binary(), map()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def version_transport_profile(organization_id, mission_id, transport_profile_id, attrs)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(transport_profile_id) and is_map(attrs) do
    with {:ok, %TransportProfile{} = current_transport_profile} <-
           fetch_transport_profile(organization_id, mission_id, transport_profile_id),
         {:ok, %TransportProfile{} = next_transport_profile} <-
           Versions.next_transport_profile(current_transport_profile, attrs) do
      persist_transport_profile(organization_id, next_transport_profile)
    end
  end

  @spec delete_transport_profile(binary(), binary(), binary(), map()) ::
          {:ok, TransportProfile.t()} | {:error, term()}
  def delete_transport_profile(
        organization_id,
        mission_id,
        transport_profile_id,
        metadata_patch \\ %{}
      )
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(transport_profile_id) and is_map(metadata_patch) do
    with {:ok, %TransportProfile{} = current_transport_profile} <-
           fetch_transport_profile(organization_id, mission_id, transport_profile_id) do
      tombstone =
        %TransportProfile{
          current_transport_profile
          | version: current_transport_profile.version + 1,
            lifecycle_state: :deleted,
            metadata:
              current_transport_profile.metadata
              |> Map.merge(metadata_patch)
              |> Map.put("deleted_at", DateTime.utc_now())
        }

      persist_transport_profile(organization_id, tombstone)
    end
  end

  defp latest_versioned_row(schema, mission_id, definition_id_field, definition_id) do
    schema
    |> where(
      [definition_row],
      field(definition_row, :mission_id) == ^mission_id and
        field(definition_row, ^definition_id_field) == ^definition_id
    )
    |> order_by([definition_row], desc: field(definition_row, :version))
    |> limit(1)
    |> Repo.one()
  end

  defp latest_versioned_row(
         schema,
         organization_id,
         mission_id,
         definition_id_field,
         definition_id
       ) do
    schema
    |> where(
      [definition_row],
      field(definition_row, :organization_id) == ^organization_id and
        field(definition_row, :mission_id) == ^mission_id and
        field(definition_row, ^definition_id_field) == ^definition_id
    )
    |> order_by([definition_row], desc: field(definition_row, :version))
    |> limit(1)
    |> Repo.one()
  end

  defp latest_versioned_rows(schema, organization_id, mission_id, definition_id_field) do
    schema
    |> where(
      [definition_row],
      field(definition_row, :organization_id) == ^organization_id and
        field(definition_row, :mission_id) == ^mission_id
    )
    |> order_by([definition_row],
      asc: field(definition_row, ^definition_id_field),
      desc: field(definition_row, :version)
    )
    |> Repo.all()
    |> latest_rows(definition_id_field)
  end

  defp latest_rows(rows, definition_id_field) do
    rows
    |> Enum.reduce(%{}, fn definition_row, acc ->
      definition_id = Map.fetch!(definition_row, definition_id_field)
      Map.put_new(acc, definition_id, definition_row)
    end)
    |> Map.values()
  end

  defp put_organization_scope(%module{} = profile, organization_id)
       when module in [ProviderProfile, TransportProfile] and is_binary(organization_id) and
              organization_id != "" do
    case profile.organization_id do
      nil ->
        {:ok, %{profile | organization_id: organization_id}}

      ^organization_id ->
        {:ok, profile}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          profile.mission_id}}
    end
  end
end
