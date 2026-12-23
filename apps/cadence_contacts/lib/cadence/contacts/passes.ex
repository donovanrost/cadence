defmodule Cadence.Contacts.Passes do
  @moduledoc """
  Passes in a time window for the console (ops M7 = scheduling S1): one row per
  provider reservation whose window overlaps `[from, to)`, `booked: true`. With
  `hand_started: true` (U78 History), hand-started contacts join as `booked: false` rows
  (`Cadence.Contacts.HandStartedPasses`).

  Station and antenna come from the reservation's newest snapshot (Cadence
  accepted, then provider confirmed, then requested). The station is matched to
  a Cadence ground station by id or code when possible. Cost and uplink are `nil`
  unless the provider supplied them; elevation is the provider's, else the matched
  predicted pass's (`Cadence.GroundNetwork.PassGeometry`, #892, one query per page).

  Provider opportunities (windows not yet booked) are not listed here; they
  need a live provider search per spacecraft.
  """

  alias Cadence.Contacts.Bookings
  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation
  alias Cadence.Contacts.Bookings.ProviderReservations
  alias Cadence.Contacts.ContactViews.PassWindows
  alias Cadence.Contacts.{HandStartedPasses, PassEnders, PassListenerOverlap, WindowCursor}
  alias Cadence.Contacts.PassRow
  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Fleet.Spacecraft
  alias Cadence.GroundNetwork.GroundStations
  alias Cadence.GroundNetwork.GroundStations.Contracts.StationRefs
  alias Cadence.GroundNetwork.PassGeometry

  @default_limit 500
  @hand_only_states ~w(defined stopped)

  @type filters :: %{
          optional(:spacecraft_id) => binary() | nil,
          optional(:spacecraft_ids) => [binary()] | nil,
          optional(:station) => binary() | nil,
          optional(:states) => [binary()] | nil,
          optional(:limit) => pos_integer(),
          optional(:order) => :asc | :desc,
          optional(:hand_started) => boolean(),
          optional(:keys) => %{reservation_ids: [binary()], scheduled_contact_ids: [binary()]},
          optional(:keys_tag) => term(),
          optional(:history) => boolean(),
          optional(:history_states) => [binary()] | nil,
          optional(:overlap) => boolean(),
          optional(:cursor) => binary() | nil,
          optional(:after) => {DateTime.t(), binary(), integer()}
        }

  @doc "A page of passes and the counts over its entire filtered window."
  def page(org, mission, from, to, filters) do
    basis =
      {:passes, org, mission, DateTime.to_unix(from, :microsecond),
       DateTime.to_unix(to, :microsecond), cursor_filters(filters)}

    with {:ok, after_key} <- WindowCursor.decode(Map.get(filters, :cursor), basis, [0, 1]) do
      filters = Map.put(filters, :after, after_key)
      station_refs = station_refs(org, mission, filters)
      filters = Map.put(filters, :station_refs, station_refs)
      result = load(org, mission, from, to, filters)

      cursor =
        if result.truncated do
          pass = List.last(result.passes)
          WindowCursor.encode(pass.starts_at, pass.id, kind(pass), basis)
        end

      {:ok,
       result |> Map.put(:next_cursor, cursor) |> add_counts(org, mission, from, to, filters)}
    end
  end

  defp cursor_filters(filters) do
    keys = [:spacecraft_id, :station, :states, :order, :hand_started, :keys_tag]

    if filters[:history],
      do: Map.take(filters, [:history, :history_states | keys]),
      else: Map.take(filters, keys)
  end

  defp add_counts(result, org, mission, from, to, filters) do
    booked_opts = reservation_opts(filters, booking_states(filters))
    hand_opts = HandStartedPasses.count_opts(org, mission, filters)
    counts = reservation_counts(org, mission, from, to, booked_opts)
    hand_started = PassWindows.hand_count(org, mission, from, to, hand_opts)
    counts = Map.merge(counts, %{hand_started: hand_started, total: counts.booked + hand_started})
    result = Map.put(result, :counts, counts)

    if filters[:history] do
      history_counts = PassWindows.history_counts(org, mission, from, to, booked_opts, hand_opts)
      Map.put(result, :history_counts, history_counts)
    else
      result
    end
  end

  defp reservation_counts(org, mission, from, to, opts) do
    if opts[:states] == [],
      do: %{booked: 0, upcoming: 0, in_contact: 0, synthetic: 0},
      else: PassWindows.reservation_counts(org, mission, from, to, opts, DateTime.utc_now())
  end

  @doc """
  The passes in a window. Each carries its `listener_overlap`, which resolves the paths of every
  booked contact around the window; `overlap: false` skips that (rows carry `listener_overlap:
  nil`) for a caller that only needs windows, stations and refs (#1051). Default `true`.
  """
  @spec load(binary(), binary(), DateTime.t(), DateTime.t(), filters()) :: map()
  def load(organization_id, mission_id, from, to, filters \\ %{}) do
    limit = Map.get(filters, :limit, @default_limit)
    order = Map.get(filters, :order, :asc)

    filters =
      Map.put_new_lazy(filters, :station_refs, fn ->
        station_refs(organization_id, mission_id, filters)
      end)

    {reservations, truncated?, history_states} =
      case booking_states(filters) do
        :none ->
          {[], false, %{}}

        states ->
          PassWindows.reservation_page(
            organization_id,
            mission_id,
            from,
            to,
            reservation_opts(filters, states)
          )
      end

    organization_id
    |> load_rows(mission_id, reservations, %{
      from: from,
      to: to,
      truncated: truncated?,
      overlap?: Map.get(filters, :overlap, true)
    })
    |> Map.update!(:passes, &PassRow.with_history_states(&1, history_states))
    |> with_hand_started(organization_id, mission_id, filters, limit, order)
    |> Map.update!(:passes, &PassGeometry.contacts(organization_id, mission_id, &1))
  end

  @default_pages 40

  @doc """
  Every pass matching `filters` in the window, paging by the keyset until the read is complete
  (E2/#1040: a decision such as "this target has no contact" is never made from a truncated read).
  `{:ok, passes}`, or `{:error, :truncated}` if `max_pages` pages (default #{@default_pages} of the
  filters' `limit`, 500 by default) still aren't the whole answer. Filter by `spacecraft_ids` to
  read only a group's targets. `overlap: false` leaves out the listener-overlap decoration (`load/5`
  says why a caller would).
  """
  @spec load_all(binary(), binary(), DateTime.t(), DateTime.t(), filters(), pos_integer()) ::
          {:ok, [map()]} | {:error, :truncated}
  def load_all(org, mission, from, to, filters \\ %{}, max_pages \\ @default_pages),
    do: collect(org, mission, from, to, filters, max_pages, [])

  defp collect(_org, _mission, _from, _to, _filters, 0, _acc), do: {:error, :truncated}

  defp collect(org, mission, from, to, filters, pages, acc) do
    result = load(org, mission, from, to, filters)
    acc = Enum.reverse(result.passes, acc)

    if result.truncated do
      last = List.last(result.passes)
      after_key = {last.starts_at, last.id, kind(last)}
      collect(org, mission, from, to, Map.put(filters, :after, after_key), pages - 1, acc)
    else
      {:ok, Enum.reverse(acc)}
    end
  end

  @doc """
  The first commandable contact of each of `spacecraft_ids` in the window: a confirmed or active
  booking whose uplink leg the provider confirmed and that ends after `from`. `{:ok, %{spacecraft_id
  => pass}}` (a craft with none is absent), the pass in the row shape of `fetch_many/3` (no
  listener overlap, no geometry).

  The bookings are read undecorated, in start order, narrowing to the craft still without a
  contact after every page, and only the winning bookings are decorated; so the read is bounded by
  what the craft need, not by the window. A read that still lacks a contact for some craft after
  `max_pages` pages of #{@default_limit} is `{:error, :truncated}`: "no contact" is never decided
  from a cut read (#1040).
  """
  @spec next_uplink_contacts(
          binary(),
          binary(),
          [binary()],
          DateTime.t(),
          DateTime.t(),
          pos_integer()
        ) :: {:ok, %{optional(binary()) => map()}} | {:error, :truncated}
  def next_uplink_contacts(_org, _mission, [], _from, _to, _max_pages), do: {:ok, %{}}

  def next_uplink_contacts(org, mission, spacecraft_ids, from, to, max_pages),
    do: first_contacts(org, mission, Enum.uniq(spacecraft_ids), {from, to}, max_pages, nil, %{})

  defp first_contacts(_org, _mission, _ids, _window, 0, _after, _found), do: {:error, :truncated}

  defp first_contacts(org, mission, ids, {from, to} = window, pages, after_key, found) do
    {reservations, more?, _history} =
      PassWindows.reservation_page(org, mission, from, to,
        spacecraft_ids: Enum.reject(ids, &is_map_key(found, &1)),
        states: ["confirmed", "active"],
        after: after_key,
        limit: @default_limit
      )

    found =
      Enum.reduce(reservations, found, fn reservation, found ->
        if is_map_key(found, reservation.spacecraft_id) or not commandable?(reservation, from),
          do: found,
          else: Map.put(found, reservation.spacecraft_id, reservation)
      end)

    if more? and Enum.any?(ids, &(not is_map_key(found, &1))) do
      last = List.last(reservations)
      key = {last.starts_at, last.provider_reservation_id, 0}
      first_contacts(org, mission, ids, window, pages - 1, key, found)
    else
      {:ok, decorated(org, mission, found)}
    end
  end

  defp commandable?(reservation, from),
    do:
      PassRow.uplink_confirmed(reservation) == true and
        DateTime.compare(reservation.ends_at, from) == :gt

  defp decorated(_org, _mission, found) when map_size(found) == 0, do: %{}

  defp decorated(org, mission, found) do
    %{passes: passes} =
      load_rows(org, mission, Map.values(found), %{
        from: nil,
        to: nil,
        truncated: false,
        overlap?: false
      })

    Map.new(passes, &{&1.spacecraft_id, &1})
  end

  # U78: hand-started contacts join only on request (`include=hand_started`), merged in the same
  # order and cut to the same limit, so the kept rows are the first `limit` of the whole list.
  defp with_hand_started(result, org, mission, %{hand_started: true} = filters, limit, order) do
    {rows, truncated?} = HandStartedPasses.load(org, mission, result.from, result.to, filters)
    merged = merge(result.passes, rows, order)

    %{
      result
      | passes: Enum.take(merged, limit),
        truncated: result.truncated or truncated? or length(merged) > limit
    }
  end

  defp with_hand_started(result, _org, _mission, _filters, _limit, _order), do: result

  defp merge(booked, [], _order), do: booked

  defp merge(booked, hand, order) do
    key = &{DateTime.to_unix(&1.starts_at, :microsecond), &1.id, kind(&1)}
    Enum.sort_by(booked ++ hand, key, order)
  end

  defp kind(%{booked: true}), do: 0
  defp kind(_hand_started), do: 1

  defp station_refs(_org, _mission, %{station: nil}), do: nil

  defp station_refs(org, mission, %{station: station}),
    do: StationRefs.matching_refs(GroundStations.station_ref_index(org, mission), station)

  defp station_refs(_org, _mission, _filters), do: nil

  defp reservation_opts(filters, states) do
    [
      spacecraft_id: Map.get(filters, :spacecraft_id),
      spacecraft_ids: Map.get(filters, :spacecraft_ids),
      keys: Map.get(filters, :keys),
      station_refs: Map.get(filters, :station_refs),
      states: if(states == :none, do: [], else: states),
      history: Map.get(filters, :history, false),
      history_states: Map.get(filters, :history_states),
      after: Map.get(filters, :after),
      order: Map.get(filters, :order, :asc),
      limit: Map.get(filters, :limit, @default_limit)
    ]
  end

  # No key to match is no booking: the read asks the database nothing.
  defp booking_states(%{keys: %{reservation_ids: [], scheduled_contact_ids: []}}), do: :none
  defp booking_states(filters), do: booked_states(Map.get(filters, :states))

  # A states filter applies to bookings in SQL (before the cut); words only a hand-started
  # contact carries (defined, stopped) match no booking.
  defp booked_states(nil), do: nil

  defp booked_states(states) do
    case Enum.reject(states, &(&1 in @hand_only_states)) do
      [] -> :none
      booked -> booked
    end
  end

  @doc """
  One pass by its reservation id, in the same row shape (U32: Review opens any pass). Writes and
  their re-reads use this: a contact id is no pass to act on.
  """
  @spec fetch(binary(), binary(), binary()) :: {:ok, map()} | {:error, :pass_not_found}
  def fetch(organization_id, mission_id, reservation_id) do
    case Bookings.fetch_provider_reservation(organization_id, mission_id, reservation_id) do
      {:ok, %ProviderReservation{} = reservation} ->
        {:ok, one(organization_id, mission_id, reservation)}

      {:error, _reason} ->
        {:error, :pass_not_found}
    end
  end

  @doc """
  Several passes by reservation id, in the row shape of `fetch/3`, keyed by id: one read of the
  reservations and one of their spacecraft and stations, however many. For a reader that needs the
  rows' own facts (names, station, AOS, notes): they carry no `listener_overlap` (`overlap: false`,
  as `load/5`) and no contact geometry. An id that is not the mission's is absent.
  """
  @spec fetch_many(binary(), binary(), [binary()]) :: %{optional(binary()) => map()}
  def fetch_many(_organization_id, _mission_id, []), do: %{}

  def fetch_many(organization_id, mission_id, reservation_ids) do
    reservations =
      organization_id
      |> ProviderReservations.fetch_many(mission_id, reservation_ids)
      |> Map.values()

    %{passes: passes} =
      load_rows(organization_id, mission_id, reservations, %{
        from: nil,
        to: nil,
        truncated: false,
        overlap?: false
      })

    Map.new(passes, &{&1.id, &1})
  end

  @doc """
  `GET /passes/:id` (U78): `fetch/3`, or a scheduled contact id (the reservation that booked it)
  or a realized contact id (the pass of the contact it realized, else, started by hand, its
  `booked: false` row). Reservation ids are tried first, so today's lookups never change, and a
  scheduled id never gives a hand-started row. Scoped to the mission like `fetch/3`.
  """
  @spec resolve(binary(), binary(), binary()) :: {:ok, map()} | {:error, :pass_not_found}
  def resolve(organization_id, mission_id, id) do
    with {:error, :pass_not_found} <- fetch(organization_id, mission_id, id),
         {:error, _not_scheduled} <- by_scheduled(organization_id, mission_id, id) do
      by_realized(organization_id, mission_id, id)
    else
      {:ok, %ProviderReservation{} = reservation} ->
        {:ok, one(organization_id, mission_id, reservation)}

      {:ok, pass} ->
        {:ok, pass}
    end
  end

  defp by_scheduled(org, mission, id) do
    case Schedule.fetch_scheduled_contact(org, mission, id) do
      {:ok, _scheduled} -> booking(org, mission, id)
      {:error, _reason} -> {:error, :not_scheduled}
    end
  end

  defp by_realized(org, mission, id) do
    case Schedule.fetch_realized_contact(org, mission, id) do
      {:ok, %RealizedContact{scheduled_contact_id: nil} = contact} ->
        {:ok, geometry(org, mission, HandStartedPasses.row(org, mission, contact))}

      {:ok, %RealizedContact{scheduled_contact_id: scheduled_id}} ->
        case booking(org, mission, scheduled_id) do
          {:ok, %ProviderReservation{} = reservation} -> {:ok, one(org, mission, reservation)}
          {:error, :pass_not_found} -> {:error, :pass_not_found}
        end

      {:error, _reason} ->
        {:error, :pass_not_found}
    end
  end

  # A scheduled contact with no booking (made through the control-plane API) has no pass row.
  defp booking(org, mission, scheduled_id) do
    case PassWindows.reservation_for_scheduled(org, mission, scheduled_id) do
      {:ok, reservation} -> {:ok, reservation}
      {:error, _reason} -> {:error, :pass_not_found}
    end
  end

  defp one(org, mission, %ProviderReservation{} = reservation) do
    %{passes: [pass]} =
      load_rows(org, mission, [reservation], %{from: nil, to: nil, truncated: false, filters: %{}})

    geometry(org, mission, pass)
  end

  defp geometry(org, mission, row), do: hd(PassGeometry.contacts(org, mission, [row]))

  defp load_rows(organization_id, mission_id, reservations, window) do
    {overlap?, window} = Map.pop(window, :overlap?, true)
    ids = for r <- reservations, is_binary(r.spacecraft_id), do: r.spacecraft_id

    {:ok, spacecraft} =
      Spacecraft.fetch_spacecrafts_in_batches(organization_id, mission_id, ids)

    window
    |> Map.merge(%{
      filters: %{},
      reservations: reservations,
      enders: PassEnders.load(organization_id, mission_id, reservations),
      stations: GroundStations.list_ground_stations(organization_id, mission_id),
      spacecraft: Map.values(spacecraft),
      # U58 (b), #361: a booked pass that loses its start to a one-connection listener. Reading it
      # resolves the paths of every booked contact around the window, so a caller that only needs
      # windows and refs (`overlap: false`, #1051) skips it and its rows carry `listener_overlap: nil`.
      overlaps: overlaps(overlap?, organization_id, mission_id, reservations)
    })
    |> build()
  end

  defp overlaps(false, _organization_id, _mission_id, _reservations), do: %{}

  defp overlaps(true, organization_id, mission_id, reservations),
    do: PassListenerOverlap.for_rows(organization_id, mission_id, reservations)

  @doc "Pure builder; see `load/5`."
  @spec build(map()) :: map()
  def build(%{reservations: reservations, stations: stations, filters: filters} = input) do
    index = StationRefs.build(stations)
    crafts = Map.new(Map.get(input, :spacecraft, []), &{&1.spacecraft_id, &1})
    states = filters |> Map.get(:states) |> List.wrap() |> MapSet.new()
    station = Map.get(filters, :station)

    enders = Map.get(input, :enders, %{})
    overlaps = Map.get(input, :overlaps, %{})

    passes =
      reservations
      |> Enum.map(
        &(&1
          |> PassRow.row(index, crafts)
          |> Map.put(:ended_by, PassEnders.ended_by(&1, enders))
          |> Map.put(:listener_overlap, Map.get(overlaps, &1.scheduled_contact_id)))
      )
      |> Enum.filter(&(state_match?(&1, states) and station_match?(&1, station)))

    %{from: input.from, to: input.to, truncated: input.truncated, passes: passes}
  end

  defp state_match?(pass, states), do: MapSet.size(states) == 0 or pass.state in states

  defp station_match?(_pass, nil), do: true

  defp station_match?(pass, station),
    do: station in [pass.station.ref, pass.station.id, pass.station.code]
end
