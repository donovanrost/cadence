defmodule Cadence.GroundNetwork.Comms.ConfigUses do
  @moduledoc """
  The ground network's share of what still uses a mission's transport or ground station
  (director 11-16, ux U82), asked through `Cadence.Fleet.ActivationParticipants.uses/4`:

  - `routes`: active routing rules from profiles and extra routes on it; a rule without a
    station is at its transport's station.
  - `profile_routes`: the latest version of each profile whose rules name it (a station entry
    without a transport means that station's transport).
  - `transports`: a station's own transports (always absent for a transport).

  Each is `%{count, items}` (items: at most 3, and only those whose line has the name it needs;
  `count` is always the full number). Contacts adds `booked_passes` and `listening_now`.
  """

  alias Cadence.Fleet.ActivationParticipants
  alias Cadence.Fleet.SpacecraftTypes
  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.GroundStations

  @doc "`except:` uses being deleted beside it, as `{kind, entity_id}` (Staging's `deleting`)."
  @spec transport_uses(binary(), binary(), [binary()], keyword()) :: %{binary() => map()}
  def transport_uses(org, mission, transport_ids, opts \\ []) do
    # Only the asked transports' stations matter here: a rule or profile entry is theirs by id.
    ctx =
      context(
        org,
        mission,
        Keyword.get(opts, :except, MapSet.new()),
        Comms.transport_stations(org, mission, transport_ids),
        transport_ids,
        []
      )

    Map.new(transport_ids, fn transport_id ->
      station = transport_station(ctx, transport_id)

      {transport_id,
       %{
         routes: routes(ctx, &(&1.transport_id == transport_id)),
         profile_routes:
           profile_routes(ctx, &profile_entry_uses_transport?(&1, transport_id, station))
       }}
    end)
  end

  @spec station_uses(binary(), binary(), [binary()], keyword()) :: %{binary() => map()}
  def station_uses(org, mission, station_ids, opts \\ []) do
    ctx =
      context(
        org,
        mission,
        Keyword.get(opts, :except, MapSet.new()),
        Map.new(Comms.transports_at_stations(org, mission, station_ids), &{&1.transport_id, &1}),
        [],
        station_ids
      )

    Map.new(station_ids, fn station_id ->
      at_station? = &(transport_station(ctx, &1) == station_id)

      {station_id,
       %{
         routes: routes(ctx, &(rule_station(ctx, &1) == station_id)),
         profile_routes:
           profile_routes(
             ctx,
             &(&1["ground_station_id"] == station_id or at_station?.(&1["transport_id"]))
           ),
         transports:
           ctx.transports
           |> Map.values()
           |> Enum.filter(&(&1.ground_station_id == station_id))
           |> Enum.reject(&MapSet.member?(ctx.except, {"transport", &1.transport_id}))
           |> Enum.sort_by(& &1.display_name)
           |> ActivationParticipants.listed(
             &(is_binary(&1.display_name) && %{id: &1.transport_id, name: &1.display_name})
           )
       }}
    end)
  end

  # Only the rules over the asked transports (or at the asked stations and their transports), and
  # the names of the spacecraft that those rules name, are read.
  defp context(org, mission, except, transports, transport_ids, station_ids) do
    stations = GroundStations.list_ground_stations(org, mission)

    %{
      org: org,
      mission: mission,
      transports: transports,
      stations: Map.new(stations, &{&1.ground_station_id, &1}),
      rules:
        org
        |> Comms.list_routing_rules_using(
          mission,
          transport_ids ++ Map.keys(transports),
          station_ids
        )
        |> Enum.reject(&going?(&1, except)),
      profiles:
        org
        |> SpacecraftTypes.list_spacecraft_types(mission)
        |> Enum.reject(&MapSet.member?(except, {"spacecraft_profile", &1.spacecraft_type_id})),
      except: except
    }
  end

  defp going?(rule, except),
    do:
      rule.origin == :spacecraft and
        MapSet.member?(except, {"spacecraft_route", rule.profile_rule_id})

  defp transport_station(ctx, transport_id) do
    case Map.get(ctx.transports, transport_id) do
      %{ground_station_id: station} -> station
      nil -> nil
    end
  end

  defp rule_station(ctx, rule),
    do:
      rule.ground_station_id ||
        transport_station(ctx, rule.transport_id)

  defp routes(ctx, uses?) do
    ctx.rules
    |> Enum.filter(&(&1.lifecycle_state == :active and uses?.(&1)))
    |> ActivationParticipants.listed_named(
      {ctx.org, ctx.mission},
      & &1.spacecraft_id,
      fn rule, names ->
        case names[rule.spacecraft_id] do
          name when is_binary(name) ->
            station = ctx.stations[rule_station(ctx, rule)]

            %{
              routing_rule_id: rule.routing_rule_id,
              name: rule.display_name,
              spacecraft: %{id: rule.spacecraft_id, name: name},
              station:
                station &&
                  %{id: station.ground_station_id, code: station.code, name: station.display_name},
              direction: if(rule.direction == :outbound, do: "uplink", else: "downlink")
            }

          _unnamed ->
            nil
        end
      end
    )
  end

  defp profile_routes(ctx, entry_uses?) do
    for profile <- ctx.profiles,
        rule <- profile.routing_rules || [],
        Enum.any?(rule["stations"] || [], entry_uses?) do
      {profile, rule}
    end
    |> ActivationParticipants.listed(fn {profile, rule} ->
      is_binary(profile.display_name) &&
        %{
          profile: %{id: profile.spacecraft_type_id, name: profile.display_name},
          rule_id: rule["id"],
          label: rule["label"]
        }
    end)
  end

  # A profile station entry without a transport means that station's transport for each leg.
  defp profile_entry_uses_transport?(entry, transport_id, station),
    do:
      entry["transport_id"] == transport_id or
        (is_nil(entry["transport_id"]) and is_binary(station) and
           entry["ground_station_id"] == station)
end
