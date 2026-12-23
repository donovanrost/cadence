defmodule Cadence.GroundNetwork.Comms.ConfigKinds.SpacecraftRoutes do
  @moduledoc """
  Derived change-set kind: a spacecraft's profile routes (DECISIONS #3).

  Routes aren't staged directly. They follow from profile routing rules, spacecraft pins,
  overrides, stations and transports. `finalize/3` runs after every other op of a change set,
  works out which spacecraft those ops affect, re-materializes their routes, and returns one
  ledger entry per spacecraft whose routes changed. Booked and running contacts keep the routes
  they were booked with, so the after-commit tail notifies the contact scheduler.
  """

  @behaviour Cadence.Platform.ConfigKind

  alias Cadence.Fleet.Spacecraft
  alias Cadence.GroundNetwork.Comms.RouteMaterializer
  alias Cadence.Platform.ConfigFields, as: F

  @impl true
  def kind, do: "spacecraft_routes"

  @impl true
  def id_prefix, do: "spacecraft"

  @impl true
  def load(organization_id, mission_id, ids),
    do: Map.new(ids, &{&1, RouteMaterializer.document(organization_id, mission_id, &1)})

  @impl true
  def normalize(_action, _id, _document),
    do: {:error, [F.error("", "Routes come from profile rules; edit the profile or an override")]}

  @impl true
  def validate(_organization_id, _mission_id, _action, _entity_id, _previous, _proposed), do: :ok

  @impl true
  def write(_organization_id, _mission_id, _action, _id, _previous, _proposed, _options),
    do: {:error, :routes_are_derived}

  @impl true
  def summary(_action, _previous, _proposed), do: "Routes regenerated"

  @impl true
  def runtime_impact(_action, _previous, _proposed), do: :contacts

  @impl true
  def finalize(organization_id, mission_id, entries) do
    ids = affected(organization_id, mission_id, entries)

    case RouteMaterializer.materialize(organization_id, mission_id, ids) do
      {:ok, []} ->
        {:ok, [], []}

      {:ok, changes} ->
        {:ok,
         Enum.map(changes, fn change ->
           %{
             kind: kind(),
             entity_id: change.spacecraft_id,
             op: :update,
             previous: change.previous,
             proposed: change.proposed
           }
         end), [:contacts]}

      {:error, errors} ->
        {:error, errors}
    end
  end

  # Which spacecraft a set of entries can change the routes of: the ones the entries name
  # (a spacecraft, its override, the craft pinned to an edited profile), and, for a station or
  # transport change that can alter what a rule selects, the craft whose pinned profile version
  # has a rule over that station or transport. They are found by id (the profiles that name them,
  # then the craft pinned to those versions), never by listing the mission's fleet. A craft
  # without a profile has no profile routes.
  defp affected(organization_id, mission_id, entries) do
    named = Enum.flat_map(entries, &spacecraft_of(organization_id, mission_id, &1))

    {stations, transports} = route_targets(entries)

    routed =
      Spacecraft.ids_routing_over(organization_id, mission_id, stations, transports)

    Enum.uniq(named ++ routed)
  end

  # The stations and transports whose change can alter what a profile rule selects: a station
  # entry's station; a transport entry's id and the stations it sits at before and after (a
  # station entry without a transport takes the station's transport).
  defp route_targets(entries) do
    entries
    |> Enum.filter(&changes_route_topology?/1)
    |> Enum.reduce({[], []}, fn
      %{kind: "ground_station", entity_id: id}, {stations, transports} ->
        {[id | stations], transports}

      %{kind: "transport", entity_id: id} = entry, {stations, transports} ->
        {Enum.reject([station_of(entry.previous), station_of(entry.proposed)], &is_nil/1) ++
           stations, [id | transports]}
    end)
  end

  defp station_of(%{"ground_station_id" => station}) when is_binary(station), do: station
  defp station_of(_document), do: nil

  defp changes_route_topology?(%{kind: "ground_station"}), do: true

  defp changes_route_topology?(%{
         kind: "transport",
         op: :update,
         previous: before,
         proposed: later
       }) do
    # The transport store refreshed the version and its artifacts. Re-plan only when a
    # station or direction change can alter which transport a profile rule selects.
    keys = ["ground_station_id", "direction_capability"]
    Map.take(before, keys) != Map.take(later, keys)
  end

  defp changes_route_topology?(%{kind: "transport"}), do: true
  defp changes_route_topology?(_entry), do: false

  defp spacecraft_of(_org, _mission, %{kind: kind, entity_id: id})
       when kind in ["spacecraft", "spacecraft_override"],
       do: [id]

  defp spacecraft_of(org, mission, %{kind: "spacecraft_profile", entity_id: id}),
    do: org |> Spacecraft.list_pinned_to_profile(mission, id) |> Enum.map(& &1.spacecraft_id)

  defp spacecraft_of(_org, _mission, _entry), do: []
end
