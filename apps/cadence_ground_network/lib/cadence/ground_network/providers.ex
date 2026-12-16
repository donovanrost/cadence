defmodule Cadence.GroundNetwork.Providers do
  @moduledoc """
  Control-plane boundary for external providers: validating a mission provider and syncing its
  inventory, resolving its context and credentials, searching opportunities, uploading orbits and
  revoking an account's mission grant. Authored configuration comes from
  `Cadence.GroundNetwork.ProviderSetup`; this module calls the provider and records what it
  observed.
  """

  alias Cadence.Boundary.Ids
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.GroundNetwork.ProviderClients
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Platform.RedactedJson
  alias Cadence.Platform.ScopedReadUpdates

  alias Cadence.GroundNetwork.Providers.Contracts.ProviderError

  alias Cadence.GroundNetwork.ProviderCredentialResolver

  alias Cadence.GroundNetwork.Providers.{
    DeliveryProfile,
    ProviderCapabilities,
    ProviderContext,
    ServiceProfile
  }

  alias Cadence.GroundNetwork.{ProviderAccountGrants, ProviderAccounts, ProviderSetup}
  alias Cadence.GroundNetwork.ProviderSetup.Contracts.MissionProvider

  alias Cadence.GroundNetwork.ProviderSetup.Contracts.ProviderConfiguration

  @inventory_limit 500
  @profile_limit 100

  @spec validate_current(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, struct()} | {:error, term()}
  def validate_current(%Scope{} = scope, mission_id, provider_id, opts \\ []) do
    with :ok <- authorize(scope, mission_id),
         {:ok, configuration} <-
           ProviderSetup.operational_configuration(
             scope.organization_id,
             mission_id,
             provider_id
           ) do
      validate(configuration, opts)
    end
  end

  @spec validate(ProviderConfiguration.t(), keyword()) :: {:ok, struct()} | {:error, term()}
  def validate(%ProviderConfiguration{} = configuration, opts \\ []) do
    configuration.provider
    |> do_validate_provider(opts)
    |> providers_changed(configuration.provider)
  end

  @spec sync_current(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, struct()} | {:error, term()}
  def sync_current(%Scope{} = scope, mission_id, provider_id, opts \\ []) do
    with :ok <- authorize(scope, mission_id),
         {:ok, configuration} <-
           ProviderSetup.operational_configuration(
             scope.organization_id,
             mission_id,
             provider_id
           ) do
      sync(configuration, opts)
    end
  end

  @spec sync(ProviderConfiguration.t(), keyword()) :: {:ok, struct()} | {:error, term()}
  def sync(%ProviderConfiguration{} = configuration, opts \\ []) do
    configuration.provider |> do_sync_provider(opts) |> providers_changed(configuration.provider)
  end

  @spec search_opportunities(binary(), binary(), binary(), map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def search_opportunities(organization_id, mission_id, provider_id, params, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(provider_id) and is_map(params) and is_list(opts) do
    with {:ok, provider} <-
           fetch_provider_version(
             organization_id,
             mission_id,
             provider_id,
             Keyword.get(opts, :provider_version)
           ),
         {:ok, search} <- prepare_search(provider, opts) do
      search.request.(params)
    end
  end

  @doc false
  def prepare_search(%MissionProvider{} = provider, opts) do
    with {:ok, context, call_opts} <- provider_context(provider, opts),
         {:ok, client} <- resolve_client(context, opts) do
      {:ok,
       %{
         capabilities: context.capabilities,
         request: &client.search_opportunities(context, &1, call_opts)
       }}
    end
  end

  @doc """
  How this provider version gets orbits (#968), and a request that uploads one spacecraft's
  ephemeris to it: `request.(provider_spacecraft_ref, ephemeris)`.
  """
  @spec prepare_ephemeris_upload(MissionProvider.t(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def prepare_ephemeris_upload(%MissionProvider{} = provider, opts) do
    with {:ok, context, call_opts} <- provider_context(provider, opts),
         {:ok, client} <- resolve_client(context, opts) do
      {:ok,
       %{
         orbit_source: ProviderCapabilities.orbit_source(context.capabilities),
         request: &client.upload_ephemeris(context, &1, &2, call_opts)
       }}
    end
  end

  @spec revoke_account_grant(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, struct()} | {:error, term()}
  def revoke_account_grant(%Scope{} = scope, grant_id, reason, opts \\ []) do
    with {:ok, revoked, _flagged} <- revoke_account_grant_flagging(scope, grant_id, reason, opts),
         do: {:ok, revoked}
  end

  @doc "`revoke_account_grant/4`, also answering how many open reservations now need review."
  @spec revoke_account_grant_flagging(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, struct(), non_neg_integer()} | {:error, term()}
  def revoke_account_grant_flagging(%Scope{} = scope, grant_id, reason, opts \\ []) do
    now = Keyword.get(opts, :now, DateTime.utc_now())

    with {:ok, revoked} <- ProviderAccountGrants.revoke(scope, grant_id, reason, opts),
         {:ok, flagged} <- grant_listener().mark_reservations_for_review(revoked, now) do
      {:ok, revoked, flagged}
    end
  end

  defp grant_listener,
    do: Application.fetch_env!(:cadence_ground_network, :grant_revocation_listener)

  defp fetch_provider_version(organization_id, mission_id, provider_id, version)
       when is_integer(version) and version > 0 do
    ProviderSetup.fetch_provider_version(organization_id, mission_id, provider_id, version)
  end

  defp fetch_provider_version(_organization_id, _mission_id, _provider_id, version),
    do: {:error, {:invalid_provider_version, version}}

  defp provider_context(%MissionProvider{} = provider, opts) do
    with {:ok, context} <- context_from_provider(provider) do
      call_opts =
        opts
        |> Keyword.drop([:client, :provider_version])
        |> Keyword.put_new(:credential_resolver, ProviderCredentialResolver.resolver(opts))

      {:ok, context, call_opts}
    end
  end

  defp resolve_client(context, opts) do
    case Keyword.fetch(opts, :client) do
      {:ok, client} -> {:ok, client}
      :error -> ProviderClients.fetch(context)
    end
  end

  defp authorize(scope, mission_id) do
    Policy.authorize(scope, :manage_mission, %{
      organization_id: scope.organization_id,
      mission_id: mission_id
    })
  end

  @spec provider_context(binary(), binary(), binary()) ::
          {:ok, ProviderContext.t()} | {:error, term()}
  def provider_context(organization_id, mission_id, provider_id) do
    with {:ok, provider} <-
           ProviderSetup.fetch_provider(organization_id, mission_id, provider_id) do
      context_from_provider(provider, require_active_grant?: true)
    end
  end

  @doc false
  @spec context_from_provider(MissionProvider.t(), keyword()) ::
          {:ok, ProviderContext.t()} | {:error, term()}
  def context_from_provider(%MissionProvider{} = provider, opts \\ []) do
    case provider.provider_account_id do
      nil -> ProviderContext.from_mission_provider(provider)
      _account_id -> context_from_account_binding(provider, opts)
    end
  end

  @spec validate_provider(Scope.t() | binary(), binary(), binary(), keyword()) ::
          {:ok, MissionProvider.t()} | {:error, term()}
  def validate_provider(scope_or_organization_id, mission_id, provider_id, opts \\ [])

  def validate_provider(%Scope{} = current_scope, mission_id, provider_id, opts) do
    with :ok <- authorize_mission_write(current_scope, mission_id) do
      validate_provider(current_scope.organization_id, mission_id, provider_id, opts)
    end
  end

  def validate_provider(organization_id, mission_id, provider_id, opts) do
    with {:ok, provider} <-
           ProviderSetup.fetch_provider(organization_id, mission_id, provider_id) do
      provider |> do_validate_provider(opts) |> providers_changed(provider)
    end
  end

  @spec sync_provider(Scope.t() | binary(), binary(), binary(), keyword()) ::
          {:ok, MissionProvider.t()} | {:error, term()}
  def sync_provider(scope_or_organization_id, mission_id, provider_id, opts \\ [])

  def sync_provider(%Scope{} = current_scope, mission_id, provider_id, opts) do
    with :ok <- authorize_mission_write(current_scope, mission_id) do
      sync_provider(current_scope.organization_id, mission_id, provider_id, opts)
    end
  end

  def sync_provider(organization_id, mission_id, provider_id, opts) do
    with {:ok, provider} <-
           ProviderSetup.fetch_provider(organization_id, mission_id, provider_id) do
      provider |> do_sync_provider(opts) |> providers_changed(provider)
    end
  end

  defp do_validate_provider(provider, opts) do
    checked_at = now(opts)

    with {:ok, context} <- context_from_provider(provider),
         {:ok, client} <- resolve_client(context, opts),
         call_opts = provider_call_opts(opts),
         {:ok, account} <- client.validate_connection(context, call_opts),
         {:ok, capabilities} <- client.capabilities(context, call_opts) do
      metadata =
        provider.metadata
        |> Map.put("control_plane", %{
          "status" => "healthy",
          "checked_at" => DateTime.to_iso8601(checked_at),
          "account" => RedactedJson.sanitize(account)
        })

      ProviderSetup.update_operational_state(provider, %{
        capabilities_document: capabilities.evidence,
        last_validated_at: checked_at,
        metadata: metadata
      })
    else
      {:error, reason} -> record_failure(provider, "control_plane", reason, checked_at)
    end
  end

  defp do_sync_provider(provider, opts) do
    synced_at = now(opts)

    with {:ok, context} <- context_from_provider(provider),
         {:ok, client} <- resolve_client(context, opts),
         call_opts = provider_call_opts(opts),
         {:ok, capabilities} <- client.capabilities(context, call_opts),
         :ok <- require_inventory_discovery(capabilities),
         {:ok, spacecraft} <- client.list_spacecraft(context, %{}, call_opts),
         {:ok, ground_stations} <- client.list_ground_stations(context, %{}, call_opts),
         {:ok, service_profiles} <- client.list_service_profiles(context, %{}, call_opts),
         {:ok, delivery_profiles} <- client.list_delivery_profiles(context, %{}, call_opts),
         {:ok, _availability} <-
           GroundStations.sync_provider_reports(
             provider.organization_id,
             provider.mission_id,
             provider.provider_id,
             ground_stations
           ),
         {:ok, _locations} <-
           GroundStations.record_provider_reports(
             provider.organization_id,
             provider.mission_id,
             provider.provider_id,
             ground_stations,
             synced_at
           ) do
      sync_document =
        build_sync_document(
          spacecraft,
          ground_stations,
          service_profiles,
          delivery_profiles,
          synced_at
        )

      metadata =
        provider.metadata
        |> Map.put("sync", %{
          "status" => "healthy",
          "checked_at" => DateTime.to_iso8601(synced_at)
        })

      ProviderSetup.update_operational_state(provider, %{
        capabilities_document: capabilities.evidence,
        inventory_sync_document: sync_document,
        last_synced_at: synced_at,
        metadata: metadata
      })
    else
      {:error, reason} -> record_failure(provider, "sync", reason, synced_at)
    end
  end

  defp authorize_mission_write(current_scope, mission_id) do
    Policy.authorize(current_scope, :manage_mission, %{
      organization_id: current_scope.organization_id,
      mission_id: mission_id
    })
  end

  defp context_from_account_binding(provider, opts) do
    with {:ok, account_version} <-
           ProviderAccounts.fetch_version(
             provider.organization_id,
             provider.provider_account_id,
             provider.provider_account_version
           ),
         {:ok, _grant} <- validate_context_grant(provider, opts) do
      ProviderContext.from_account_binding(provider, account_version)
    end
  end

  defp validate_context_grant(provider, opts) do
    if Keyword.get(opts, :require_active_grant?, true) do
      ProviderAccountGrants.validate_binding(
        provider.organization_id,
        provider.mission_id,
        provider.provider_account_id,
        provider.provider_account_version,
        provider.provider_account_grant_id,
        provider.provider_account_grant_version
      )
    else
      ProviderAccountGrants.fetch_version(
        provider.organization_id,
        provider.provider_account_grant_id,
        provider.mission_id,
        provider.provider_account_grant_version
      )
    end
  end

  defp provider_call_opts(opts) do
    opts
    |> Keyword.drop([:client, :now])
    |> Keyword.put_new(:request_id, Ids.new("provider_request"))
    |> Keyword.put_new(:credential_resolver, ProviderCredentialResolver.resolver(opts))
  end

  defp require_inventory_discovery(%ProviderCapabilities{} = capabilities) do
    if ProviderCapabilities.supports?(capabilities, :inventory_discovery) do
      :ok
    else
      {:error,
       ProviderError.from_response(422, %{
         "error" => %{
           "code" => "unsupported_capability",
           "detail" => "provider does not support inventory discovery"
         }
       })}
    end
  end

  defp build_sync_document(
         spacecraft,
         ground_stations,
         service_profiles,
         delivery_profiles,
         synced_at
       ) do
    %{
      "synced_at" => DateTime.to_iso8601(synced_at),
      "spacecraft" => bounded_page(spacecraft, @inventory_limit, &inventory_summary/1),
      "ground_stations" => bounded_page(ground_stations, @inventory_limit, &inventory_summary/1),
      "service_profiles" =>
        bounded_page(service_profiles, @profile_limit, &service_profile_summary/1),
      "delivery_profiles" =>
        bounded_page(delivery_profiles, @profile_limit, &delivery_profile_summary/1)
    }
  end

  defp bounded_page(items, limit, mapper) do
    %{
      "total_count" => length(items),
      "cached_count" => min(length(items), limit),
      "truncated" => length(items) > limit,
      "items" => items |> Enum.take(limit) |> Enum.map(mapper)
    }
  end

  defp inventory_summary(item) when is_map(item) do
    item
    |> RedactedJson.sanitize()
    |> Map.take(~w(id name display_name region antenna_count synthetic state))
  end

  defp service_profile_summary(%ServiceProfile{} = profile) do
    %{
      "id" => profile.id,
      "version" => profile.version,
      "display_name" => profile.display_name,
      "service_kind" => profile.service_kind,
      "direction" => Atom.to_string(profile.direction),
      "supported_delivery_kinds" => profile.supported_delivery_kinds,
      "data_families" => profile.data_families,
      "minimum_duration_seconds" => profile.minimum_duration_seconds,
      "state" => Atom.to_string(profile.state)
    }
  end

  defp delivery_profile_summary(%DeliveryProfile{} = profile) do
    summary = %{
      "id" => profile.id,
      "version" => profile.version,
      "display_name" => profile.display_name,
      "direction" => Atom.to_string(profile.direction),
      "delivery_kind" => profile.delivery_kind,
      "supported_service_profile_refs" => profile.supported_service_profile_refs,
      "state" => Atom.to_string(profile.state),
      "operator_summary" => profile.operator_summary,
      "target" => profile.target,
      "framing" => profile.framing,
      "diagnostics" => profile.diagnostics,
      "egress" => profile.egress
    }

    if profile.delivery_auth == :mtls,
      do: Map.put(summary, "delivery_auth", "mtls"),
      else: summary
  end

  @doc """
  Records a failed observation (`"control_plane"` or `"sync"`) the caller ended itself, such as a
  call it stopped waiting for, the way a failed call records its own.
  """
  @spec record_provider_failure(MissionProvider.t(), binary(), term()) :: {:error, term()}
  def record_provider_failure(%MissionProvider{} = provider, observation, reason)
      when observation in ["control_plane", "sync"] do
    provider
    |> record_failure(observation, reason, now([]))
    |> providers_changed(provider)
  end

  defp record_failure(provider, observation, reason, at) do
    metadata =
      Map.put(provider.metadata, observation, %{
        "status" => "failed",
        "checked_at" => DateTime.to_iso8601(at),
        "error" => encode_error(reason)
      })

    _result = ProviderSetup.update_operational_state(provider, %{metadata: metadata})
    {:error, reason}
  end

  # A validate or sync outcome, failed or not, is on the providers read (its health, the last sync
  # and the station count): its `providers` live update (#972), after the record is written.
  defp providers_changed(result, %MissionProvider{} = provider) do
    ScopedReadUpdates.publish(:providers_changed, provider.organization_id, provider.mission_id)
    result
  end

  defp encode_error(%ProviderError{} = error), do: ProviderError.to_map(error)
  defp encode_error(reason), do: RedactedJson.sanitize(reason)

  defp now(opts),
    do: Keyword.get(opts, :now, DateTime.utc_now()) |> DateTime.truncate(:microsecond)
end
