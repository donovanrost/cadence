defmodule Cadence.GroundNetwork.CommsDirectory do
  @moduledoc """
  Ground stations, transports and routing rules for the Setup comms screens.
  Edits go through mission change sets (`ground_station` / `transport` kinds);
  these are the reads. Callers authorize first.

  The model has no station↔transport link, so a station's `transport_count`
  and a transport's `station` are `nil` (unknown) rather than invented.
  """

  alias Cadence.GroundNetwork.Comms.Contracts.{RoutingRule, Transport}
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation

  alias Cadence.GroundNetwork.ProviderSetup

  alias Cadence.Fleet.ChangeSets
  alias Cadence.Platform.Auth.Contracts.Scope

  alias Cadence.GroundNetwork.{ProviderAccountGrants, ProviderAccounts}

  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.CommsViews.ProviderHealth
  alias Cadence.GroundNetwork.EphemerisViews.Pairs

  @default_limit 100
  @max_limit 500

  @spec stations(binary(), binary(), keyword()) :: [map()]
  def stations(organization_id, mission_id, opts \\ []) do
    stations =
      organization_id
      |> GroundStations.list_ground_stations(mission_id, opts)
      |> archived_last()

    taken = stations |> Enum.map(& &1.code) |> Enum.reject(&is_nil/1)

    stations
    |> Enum.map(fn %GroundStation{} = station ->
      %{
        id: station.ground_station_id,
        display_name: station.display_name,
        code: station.code,
        # U25: never invent a code; offer one only where none is set.
        suggested_code:
          if(is_nil(station.code),
            do: GroundStations.suggest_station_code(station.display_name, taken)
          ),
        provider: station.provider,
        region: station.region,
        lifecycle_state: station.lifecycle_state,
        transport_count: nil,
        routing_rule_count: nil,
        health: nil,
        # #890: the location pass prediction uses (the mission's, else the provider's), the
        # provider's own report, and the elevation mask.
        location: GroundStation.effective_location(station),
        provider_location: provider_location(station.provider_location),
        elevation_mask_deg: station.elevation_mask_deg
      }
    end)
  end

  defp provider_location(nil), do: nil

  defp provider_location(location),
    do: Map.take(location, [:latitude_deg, :longitude_deg, :height_m, :reported_at])

  @doc """
  The mission's ground-network providers with their account and station count.
  `account.name` is `nil` when the scope can't read organization accounts
  (organization admins can). Status fields are the provider's own: lifecycle
  plus the last validation and sync times; nothing is inferred.
  """
  @spec providers(Scope.t(), binary()) :: [map()]
  def providers(scope, mission_id) do
    organization_id = scope.organization_id

    station_counts =
      organization_id
      |> GroundStations.list_ground_stations(mission_id)
      |> Enum.frequencies_by(& &1.provider)

    grants = grant_states(organization_id, mission_id)
    ephemeris = Pairs.buckets(organization_id, mission_id)

    organization_id
    |> ProviderSetup.list_providers(mission_id)
    |> Enum.map(&provider_row(scope, &1, station_counts, grants, ephemeris))
  end

  @doc "One provider's row, as `providers/2` lists it (L12 writes answer with it)."
  @spec provider(Scope.t(), struct()) :: map()
  def provider(scope, provider) do
    station_counts =
      scope.organization_id
      |> GroundStations.list_ground_stations(provider.mission_id)
      |> Enum.frequencies_by(& &1.provider)

    provider_row(
      scope,
      provider,
      station_counts,
      grant_states(scope.organization_id, provider.mission_id),
      Pairs.buckets(scope.organization_id, provider.mission_id)
    )
  end

  defp provider_row(scope, provider, station_counts, grants, ephemeris) do
    %{
      id: provider.provider_id,
      name: provider.display_name,
      provider_type: provider.provider_type,
      version: provider.version,
      # A policy without a mode is approval_required, as DeliveryPolicy.normalize/1 reads it.
      policy_mode: (provider.delivery_policy_document || %{})["mode"] || "approval_required",
      # null for a direct binding (no account; grant is null too). fe-setup 377e08c79.
      account:
        provider.provider_account_id &&
          %{
            id: provider.provider_account_id,
            name: account_name(scope, provider.provider_account_id)
          },
      grant:
        provider.provider_account_grant_id &&
          %{
            id: provider.provider_account_grant_id,
            version: provider.provider_account_grant_version,
            state: Map.get(grants, provider.provider_account_grant_id, :revoked)
          },
      status: %{
        lifecycle_state: provider.lifecycle_state,
        last_validated_at: provider.last_validated_at,
        last_synced_at: provider.last_synced_at
      },
      health: ProviderHealth.of(provider),
      station_count: Map.get(station_counts, provider.display_name, 0),
      ephemeris: ephemeris(provider, Map.get(ephemeris, provider.provider_id, %{}))
    }
  end

  # How the provider gets orbits (#968) and its bound spacecraft with a current element set, by
  # bucket (`EphemerisStates.buckets/2`). Counts, never rows (500 floor). `orbit_source` is what
  # the provider declared: nil when it declared nothing, though it then behaves as lookup.
  @orbit_sources ~w(accepts_ephemeris_upload looks_up_by_norad_id)

  defp ephemeris(provider, buckets) do
    declared = get_in(provider.capabilities_document || %{}, ["orbit", "source"])

    %{
      orbit_source: if(declared in @orbit_sources, do: declared),
      uploaded: Map.get(buckets, "uploaded", 0),
      failed: Map.get(buckets, "failed", 0),
      pending: Map.get(buckets, "pending", 0),
      not_ready: Map.get(buckets, "not_ready", 0),
      lookup: Map.get(buckets, "lookup", 0),
      norad_id_missing: Map.get(buckets, "norad_id_missing", 0)
    }
  end

  # The grant's current state; a grant with no active version reads as revoked.
  defp grant_states(organization_id, mission_id) do
    organization_id
    |> ProviderAccountGrants.list_for_mission(mission_id, active_only?: false)
    |> Map.new(&{&1.provider_account_grant_id, &1.lifecycle_state})
  end

  defp account_name(scope, account_id) do
    case ProviderAccounts.fetch(scope, account_id) do
      {:ok, account, _version} -> account.display_name
      _unavailable -> nil
    end
  end

  @spec transports(binary(), binary(), keyword()) :: [map()]
  def transports(organization_id, mission_id, opts \\ []) do
    rule_counts = Comms.active_rule_counts_by_transport(organization_id, mission_id)

    organization_id
    |> Comms.list_transports(mission_id, opts)
    |> archived_last()
    |> Enum.map(fn %Transport{} = transport ->
      %{
        id: transport.transport_id,
        display_name: transport.display_name,
        version: transport.version,
        origin: transport.origin,
        transport_kind: transport.transport_kind,
        direction_capability: transport.direction_capability,
        lifecycle_state: transport.lifecycle_state,
        station: nil,
        routing_rule_count: Map.get(rule_counts, transport.transport_id, 0)
      }
    end)
  end

  @doc """
  One transport with its editable document, exactly as the `transport`
  change-set kind loads it, so the edit form prefills with the same paths it
  stages (see `Cadence.Fleet.ConfigKindSchema`).
  """
  @spec transport(binary(), binary(), binary()) :: {:ok, map()} | {:error, :transport_not_found}
  def transport(organization_id, mission_id, transport_id) do
    with {:ok, %Transport{} = transport} <-
           Comms.fetch_transport(organization_id, mission_id, transport_id),
         %{} = document <-
           "transport"
           |> ChangeSets.fetch_kind!()
           |> then(& &1.load(organization_id, mission_id, [transport_id]))
           |> Map.get(transport_id) do
      {:ok,
       %{
         id: transport.transport_id,
         version: transport.version,
         lifecycle_state: transport.lifecycle_state,
         delivery_auth: delivery_auth(transport),
         document:
           Map.take(
             document,
             ~w(display_name origin transport_kind direction_capability configuration
                mission_provider_id mission_provider_version service_profile_ref
                delivery_profile_ref)
           )
       }}
    else
      _missing -> {:error, :transport_not_found}
    end
  end

  # #1105: how a provider-managed transport's deliveries authenticate; nil for any other origin.
  defp delivery_auth(%Transport{origin: :provider_managed, configuration: configuration}),
    do: if(configuration["delivery_auth"] == "mtls", do: "mtls", else: "plaintext")

  defp delivery_auth(%Transport{}), do: nil

  @doc """
  Paged routing rules, one statement for the page and one for the total. `cursor` is an opaque
  offset string from the previous page. Filters: `spacecraft_id`, `transport_id`, and `direction`
  and `role` together name one routing group.
  """
  @spec routing_rules(binary(), binary(), map()) :: {:ok, map()} | {:error, map()}
  def routing_rules(organization_id, mission_id, params) do
    with {:ok, limit} <- limit(params["limit"]),
         {:ok, offset} <- offset(params["cursor"]),
         {:ok, filters} <- rule_filters(params) do
      transports =
        organization_id
        |> Comms.list_transports(mission_id)
        |> Map.new(&{&1.transport_id, &1.display_name})

      page = Comms.page_routing_rules(organization_id, mission_id, filters, limit, offset)
      total = Comms.count_listed_routing_rules(organization_id, mission_id, filters)
      next = offset + length(page)

      {:ok,
       %{
         rules: Enum.map(page, fn {rule, name} -> rule(rule, name, transports) end),
         total: total,
         next_cursor: if(next < total, do: Integer.to_string(next))
       }}
    end
  end

  @doc """
  Active routing rules grouped by transport, direction and role (ux pass-2 #10), so a
  thousand per-spacecraft rules read as a few lines:
  `[%{transport: %{id, name}, direction, role, enabled_count, disabled_count, spacecraft_count}]`.
  """
  @spec routing_rule_groups(binary(), binary()) :: [map()]
  def routing_rule_groups(organization_id, mission_id) do
    transports =
      organization_id
      |> Comms.list_transports(mission_id)
      |> Map.new(&{&1.transport_id, &1.display_name})

    organization_id
    |> Comms.routing_rule_group_counts(mission_id)
    |> Enum.map(fn group ->
      %{
        # An archived transport has no name in the active list; its id keeps `name` non-null.
        transport: %{
          id: group.transport_id,
          name: transports[group.transport_id] || group.transport_id
        },
        direction: group.direction,
        role: group.role,
        enabled_count: group.enabled_count,
        disabled_count: group.disabled_count,
        spacecraft_count: group.spacecraft_count
      }
    end)
    |> Enum.sort_by(&{&1.transport.name || "", &1.direction, &1.role})
  end

  defp rule(%RoutingRule{} = rule, spacecraft_name, transports) do
    %{
      id: rule.routing_rule_id,
      display_name: rule.display_name,
      purpose: rule.purpose_label,
      direction: rule.direction,
      role: rule.role,
      enabled: rule.enabled?,
      active: rule.lifecycle_state == :active,
      spacecraft: %{id: rule.spacecraft_id, name: spacecraft_name},
      transport: %{
        id: rule.transport_id,
        display_name: transports[rule.transport_id],
        version: rule.transport_version
      }
    }
  end

  @directions Enum.map(RoutingRule.directions(), &Atom.to_string/1)
  @roles Enum.map(RoutingRule.roles(), &Atom.to_string/1)

  defp rule_filters(params) do
    with {:ok, direction} <- vocabulary(params["direction"], :direction, @directions),
         {:ok, role} <- vocabulary(params["role"], :role, @roles) do
      {:ok,
       %{
         spacecraft_id: present(params["spacecraft_id"]),
         transport_id: present(params["transport_id"]),
         direction: direction,
         role: role
       }}
    end
  end

  defp vocabulary(value, field, allowed) do
    case present(value) do
      nil ->
        {:ok, nil}

      value ->
        if value in allowed,
          do: {:ok, value},
          else: {:error, %{field => "must be one of #{Enum.join(allowed, ", ")}"}}
    end
  end

  defp present(value) when value in [nil, ""], do: nil
  defp present(value) when is_binary(value), do: value
  defp present(_value), do: nil

  defp limit(nil), do: {:ok, @default_limit}

  defp limit(value) do
    case Integer.parse(to_string(value)) do
      {n, ""} when n in 1..@max_limit -> {:ok, n}
      _other -> {:error, %{limit: "must be an integer from 1 to #{@max_limit}"}}
    end
  end

  defp offset(nil), do: {:ok, 0}

  defp offset(cursor) do
    case Integer.parse(to_string(cursor)) do
      {n, ""} when n >= 0 -> {:ok, n}
      _other -> {:error, %{cursor: "is not a valid cursor"}}
    end
  end

  # U82: with ?include_archived, archived rows follow the active ones (each group keeps its order).
  defp archived_last(rows), do: Enum.sort_by(rows, &(&1.lifecycle_state == :archived))
end
