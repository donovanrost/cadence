defmodule Cadence.Workspace.ProfileRouting do
  @moduledoc """
  Profile routing (P2) and overrides (P3) for the Setup profile page
  (`docs/apogee/domain/profile-routing.md` §5). Callers authorize first.

  - `rules/3`: the profile's rules with station codes, legs, the number of routes they
    generate for spacecraft on the current version, and three sample route names.
  - `overrides/3,4`: every override held by a spacecraft on the profile (or by one of them, with
    the `spacecraft_id` option), with the profile value it replaces, "since rN" from the
    change-set ledger (nil when set outside change sets), and `redundant` when it now equals the
    profile value.
  - `extra_routes/3` (ux U79): every extra route (`origin: spacecraft`) a spacecraft on the
    profile has of its own, one entry per route with its legs in the profile rules' words.
  """

  alias Cadence.Fleet.ChangeSets
  alias Cadence.Fleet.ProfileOverrideCursor
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema
  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.GroundStations

  @samples 3

  @spec rules(String.t(), String.t(), SpacecraftType.t()) :: [map()]
  def rules(organization_id, mission_id, %SpacecraftType{} = profile) do
    stations =
      organization_id
      |> GroundStations.list_ground_stations(mission_id)
      |> Map.new(&{&1.ground_station_id, &1})

    counts =
      Comms.profile_route_counts(
        organization_id,
        mission_id,
        profile.spacecraft_type_id,
        profile.version
      )

    Enum.map(profile.routing_rules, fn rule ->
      %{
        id: rule["id"],
        label: rule["label"],
        name_template: rule["name_template"],
        enabled: rule["enabled"],
        stations: Enum.map(rule["stations"], &station(&1, stations)),
        legs:
          Enum.map(rule["legs"], &%{direction: &1["direction"], role: &1["role"] || "primary"}),
        route_count: Map.get(counts, rule["id"], 0),
        samples:
          Comms.profile_route_samples(
            organization_id,
            mission_id,
            profile.spacecraft_type_id,
            profile.version,
            rule["id"],
            @samples
          )
      }
    end)
  end

  @spec overrides(String.t(), String.t(), SpacecraftType.t(), keyword()) :: [map()]
  def overrides(organization_id, mission_id, %SpacecraftType{} = profile, opts \\ []) do
    organization_id
    |> Spacecraft.list_profile_overrides(
      mission_id,
      profile.spacecraft_type_id,
      Keyword.get(opts, :spacecraft_id)
    )
    |> overrides_of(mission_id, profile)
    |> Enum.sort_by(&{&1.spacecraft.name, &1.path})
  end

  @default_limit 100
  @max_limit 200

  @doc """
  One page of the profile's overrides, by spacecraft name, id, then path (`opts`: `:cursor`,
  `:limit` 1-#{@max_limit}, default #{@default_limit}, `:spacecraft_id`), with the whole count. The
  ledger is read for the page's spacecraft only.
  """
  @spec overrides_page(String.t(), String.t(), SpacecraftType.t(), keyword()) ::
          {:ok, %{overrides: [map()], total: non_neg_integer(), next_cursor: binary() | nil}}
          | {:error, :invalid_cursor}
  def overrides_page(organization_id, mission_id, %SpacecraftType{} = profile, opts \\ []) do
    size = page_size(Keyword.get(opts, :limit))
    spacecraft_id = Keyword.get(opts, :spacecraft_id)

    with {:ok, after_key} <- ProfileOverrideCursor.decode(Keyword.get(opts, :cursor)) do
      held =
        Spacecraft.page_profile_overrides(
          organization_id,
          mission_id,
          profile.spacecraft_type_id,
          limit: size + 1,
          after: after_key,
          spacecraft_id: spacecraft_id
        )

      {page, more} = Enum.split(held, size)

      total =
        organization_id
        |> Spacecraft.profile_override_counts(
          mission_id,
          profile.spacecraft_type_id,
          spacecraft_id
        )
        |> Map.values()
        |> Enum.sum()

      {:ok,
       %{
         overrides: overrides_of(page, mission_id, profile),
         total: total,
         next_cursor: if(more != [], do: cursor_of(List.last(page)))
       }}
    end
  end

  defp cursor_of(%{display_name: name, spacecraft_id: id, path: path}),
    do: ProfileOverrideCursor.encode({name, id, path})

  defp page_size(limit) when is_integer(limit) and limit in 1..@max_limit, do: limit
  defp page_size(_limit), do: @default_limit

  # The held overrides with the profile value each replaces and "since rN" from the ledger, read
  # once for the spacecraft that hold them.
  defp overrides_of(held, mission_id, profile) do
    ledger =
      ChangeSets.entity_entries_many(
        mission_id,
        "spacecraft_override",
        held |> Enum.map(& &1.spacecraft_id) |> Enum.uniq()
      )

    for %{spacecraft_id: spacecraft_id, display_name: name, path: path, override: override} <-
          held do
      profile_value = profile_value(profile, path)

      %{
        spacecraft: %{id: spacecraft_id, name: name},
        section: section(path),
        path: path,
        profile_value: profile_value,
        spacecraft_value: override.value,
        reason: override.reason,
        since_revision: since(Map.get(ledger, spacecraft_id, []), path),
        set_at: override.set_at,
        actor: override.set_by,
        redundant: profile_value == override.value
      }
    end
  end

  @spec extra_routes(String.t(), String.t(), SpacecraftType.t()) :: [map()]
  def extra_routes(organization_id, mission_id, %SpacecraftType{} = profile) do
    rules = Comms.list_extra_route_rules(organization_id, mission_id)

    # Only the spacecraft that have an extra route are looked up, and only those on this profile.
    names =
      organization_id
      |> Spacecraft.list_pinned_to_profile(mission_id, profile.spacecraft_type_id,
        spacecraft_ids: rules |> Enum.map(& &1.spacecraft_id) |> Enum.uniq()
      )
      |> Map.new(&{&1.spacecraft_id, &1.display_name})

    stations =
      organization_id
      |> GroundStations.list_ground_stations(mission_id)
      |> Map.new(&{&1.ground_station_id, &1})

    rules
    |> Enum.filter(&Map.has_key?(names, &1.spacecraft_id))
    |> Enum.group_by(& &1.profile_rule_id)
    |> Enum.map(fn {route_id, [first | _] = legs} ->
      %{
        spacecraft: %{id: first.spacecraft_id, name: names[first.spacecraft_id]},
        route_id: route_id,
        name: first.display_name,
        station: extra_station(first.ground_station_id, stations),
        legs: legs |> Enum.flat_map(&legs/1) |> Enum.sort_by(&(&1.direction != "downlink"))
      }
    end)
    |> Enum.sort_by(&{&1.spacecraft.name || "", &1.name || ""})
  end

  # The rows' model directions in the profile rules' words (inbound = downlink).
  defp legs(%{direction: :inbound, role: role}), do: [%{direction: "downlink", role: text(role)}]
  defp legs(%{direction: :outbound, role: role}), do: [%{direction: "uplink", role: text(role)}]

  defp legs(%{direction: :bidirectional, role: role}),
    do: [%{direction: "downlink", role: text(role)}, %{direction: "uplink", role: text(role)}]

  defp legs(_rule), do: []

  defp text(nil), do: "primary"
  defp text(role), do: to_string(role)

  defp extra_station(nil, _stations), do: nil

  defp extra_station(id, stations) do
    case Map.get(stations, id) do
      nil -> %{id: id, code: nil, name: nil}
      station -> %{id: id, code: station.code, name: station.display_name}
    end
  end

  defp station(%{"ground_station_id" => id, "transport_id" => transport}, stations) do
    case Map.get(stations, id) do
      nil ->
        %{id: id, code: nil, name: nil, transport_id: transport}

      station ->
        %{id: id, code: station.code, name: station.display_name, transport_id: transport}
    end
  end

  defp profile_value(profile, "routing." <> rest) do
    [rule_id, field] = String.split(rest, ".", parts: 2)

    case Enum.find(profile.routing_rules, &(&1["id"] == rule_id)) do
      nil -> nil
      _rule when field == "excluded_stations" -> []
      rule -> rule["enabled"]
    end
  end

  defp profile_value(profile, path), do: Schema.value(profile, path)

  defp section("routing." <> _), do: :routing
  defp section("frame_parameters." <> _), do: :framing
  defp section(path) when path in ["downlink_protocol", "uplink_protocol"], do: :framing
  defp section("catalog_revision_id"), do: :catalog
  defp section(_path), do: :other

  # The newest change-set revision that set or changed this override, from the spacecraft's
  # ledger entries (newest first).
  defp since(entries, path) do
    key = String.replace(path, ".", "/")

    entries
    |> Enum.find(
      &(key in &1.paths or Enum.any?(&1.paths, fn p -> String.starts_with?(p, key <> ".") end))
    )
    |> case do
      nil -> nil
      entry -> entry.revision_number
    end
  end
end
