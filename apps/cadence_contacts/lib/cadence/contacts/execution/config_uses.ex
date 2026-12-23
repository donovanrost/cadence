defmodule Cadence.Contacts.Execution.ConfigUses do
  @moduledoc """
  Contacts' share of what still uses a mission's transport or ground station (director 11-16, ux
  U82), asked through `Cadence.Fleet.ActivationParticipants.uses/4`, and of what is still
  ahead of a spacecraft that is archived (#49/#50, L22):

  - `booked_passes`: reservations still booked ahead (`ReservationActivity.booked_ahead/3`), as
    `%{count, next_at}`.
  - `listening_now`: open contacts (defined, active) on it, as `%{count, items}` (items: at most
    3, only those with the names their line needs; `count` is the full number).
  - for a spacecraft: `reserved` (any provider reservation ever), `booked_passes` (still ahead)
    and `earliest_pass_at`.
  """

  alias Cadence.Contacts.Bookings.ReservationActivity
  alias Cadence.Contacts.Schedule.OpenContacts
  alias Cadence.Fleet.ActivationParticipants
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.GroundNetwork.Comms
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.GroundNetwork.GroundStations.Contracts.StationRefs

  @spec transport_uses(binary(), binary(), [binary()]) :: %{binary() => map()}
  def transport_uses(org, mission, transport_ids) do
    # The listening contacts it names are on these transports, so these are the ones whose
    # stations are read.
    ctx = context(org, mission, Comms.transport_stations(org, mission, transport_ids))
    {booked, open} = reads(org, mission)

    Map.new(transport_ids, fn transport_id ->
      {transport_id,
       %{
         booked_passes: booked(booked, &reservation_transport?(&1, transport_id)),
         listening_now: listening(ctx, open, &(&1.metadata["transport_id"] == transport_id))
       }}
    end)
  end

  @spec station_uses(binary(), binary(), [binary()]) :: %{binary() => map()}
  def station_uses(org, mission, station_ids) do
    ctx =
      context(
        org,
        mission,
        Map.new(Comms.transports_at_stations(org, mission, station_ids), &{&1.transport_id, &1})
      )

    {booked, open} = reads(org, mission)

    Map.new(station_ids, fn station_id ->
      at_station? = &(transport_station(ctx, &1) == station_id)

      {station_id,
       %{
         booked_passes: booked(booked, &(station_id in reservation_stations(ctx, &1))),
         listening_now: listening(ctx, open, &at_station?.(&1.metadata["transport_id"]))
       }}
    end)
  end

  @doc "`%{id => %{reserved, booked_passes, earliest_pass_at}}` for every id asked."
  @spec spacecraft_uses(binary(), binary(), [binary()]) :: %{binary() => map()}
  def spacecraft_uses(_org, _mission, []), do: %{}

  def spacecraft_uses(org, mission, spacecraft_ids) do
    reserved = ReservationActivity.spacecraft_with_reservations(org, mission, spacecraft_ids)
    upcoming = ReservationActivity.upcoming(org, mission, spacecraft_ids, DateTime.utc_now())

    Map.new(spacecraft_ids, fn id ->
      passes = Map.get(upcoming, id, %{count: 0, earliest: nil})

      {id,
       %{
         reserved: MapSet.member?(reserved, id),
         booked_passes: passes.count,
         earliest_pass_at: passes.earliest
       }}
    end)
  end

  defp reads(org, mission) do
    {ReservationActivity.booked_ahead(org, mission, DateTime.utc_now()),
     OpenContacts.list(org, mission)}
  end

  defp context(org, mission, transports) do
    %{
      org: org,
      mission: mission,
      transports: transports,
      stations:
        Map.new(GroundStations.list_ground_stations(org, mission), &{&1.ground_station_id, &1}),
      station_index: GroundStations.station_ref_index(org, mission)
    }
  end

  defp transport_station(ctx, transport_id) do
    case Map.get(ctx.transports, transport_id) do
      %{ground_station_id: station} -> station
      nil -> nil
    end
  end

  defp booked(ahead, uses?) do
    reservations = Enum.filter(ahead, uses?)

    %{
      count: length(reservations),
      next_at: reservations |> Enum.map(& &1.starts_at) |> Enum.min(DateTime, fn -> nil end)
    }
  end

  # The downlink transport, or an uplink leg's.
  defp reservation_transport?(reservation, transport_id),
    do:
      reservation.transport_id == transport_id or
        get_in(reservation.request_document || %{}, ["uplink", "transport_id"]) == transport_id

  defp reservation_stations(ctx, reservation) do
    ref =
      Enum.find_value(
        [
          reservation.provider_confirmed_snapshot_document,
          Map.get(reservation, :requested_snapshot_document),
          reservation.request_document
        ],
        &(is_map(&1) && &1["ground_station_ref"])
      )

    transport_station = transport_station(ctx, reservation.transport_id)
    Enum.reject([StationRefs.resolve(ref, ctx.station_index).id, transport_station], &is_nil/1)
  end

  defp listening(ctx, open, uses?) do
    open
    |> Enum.filter(&uses?.(%{&1 | metadata: &1.metadata || %{}}))
    |> ActivationParticipants.listed_named(
      {ctx.org, ctx.mission},
      &spacecraft_id/1,
      &listening_item(ctx, &1, &2)
    )
  end

  defp listening_item(ctx, contact, names) do
    with id when is_binary(id) <- spacecraft_id(contact),
         name when is_binary(name) <- names[id] do
      station = ctx.stations[transport_station(ctx, contact.metadata["transport_id"])]

      %{
        realized_contact_id: contact.realized_contact_id,
        spacecraft: %{id: id, name: name},
        station_code: station && station.code,
        starts_at: contact.realized_at || contact.initial_time
      }
    else
      _unnamed -> nil
    end
  end

  defp spacecraft_id(contact),
    do:
      Enum.find_value(
        contact.source_endpoint_refs || [],
        &SourceEndpoints.spacecraft_id_from_managed_source_endpoint/1
      )
end
