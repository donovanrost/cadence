defmodule Cadence.Contacts.ContactViews.PassWindows do
  @moduledoc """
  The window queries behind the console's passes read (ops M7, U78 History):

    * `reservations/5`: provider reservations whose window overlaps `[from, to)`;
    * `reservation_page/5`: the same reservation page, with History states when requested;
    * `hand_started/5`: realized contacts with no scheduled contact (started by hand, #84) whose
      time overlaps `[from, to)`;
    * `reservation_for_scheduled/3`: the reservation that booked a scheduled contact.

  The window queries take `:order` (`:asc`, the default, or `:desc` by start), `:limit` (default
  500), `:states` (lifecycle words; nil for any), `:station_refs`, and an optional `:after`
  key. `reservations/5` returns `{entries, more?}`. `reservation_page/5` and `hand_started/5`
  return `{entries, more?, history_states_by_id}`, with an empty state map outside History mode.
  History uses a window of starts and the same state classification for the page, filters and counts.
  """

  import Ecto.Query

  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation
  alias Cadence.Contacts.Bookings.Store.ProviderReservationRow
  alias Cadence.Contacts.Schedule.ContactStore.RealizedContactRow
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Platform.Repo

  @default_limit 500
  @open ~w(defined active)
  @upcoming ~w(confirmed active)
  @dead ~w(rejected canceling canceled failed)
  @history_states ~w(requesting requested confirmed in_contact ended rejected unknown canceling canceled)

  @doc "The selectable History states. Not-started contacts have a count but no filter."
  def history_states, do: @history_states

  @doc """
  The scheduled contacts booked FROM these opportunity snapshots (a reservation's
  `contact_opportunity_snapshot_id` in `snapshot_ids`): a plan's own bookings, as a set of ids.
  Read by snapshot id (`provider_reservations_snapshot_idx`), with no window and no cap.
  """
  @spec contacts_booked_from(binary(), binary(), [binary()]) :: MapSet.t(binary())
  def contacts_booked_from(_org, _mission, []), do: MapSet.new()

  def contacts_booked_from(org, mission, snapshot_ids) do
    ProviderReservationRow
    |> where(
      [r],
      r.organization_id == ^org and r.mission_id == ^mission and
        r.contact_opportunity_snapshot_id in ^snapshot_ids and not is_nil(r.scheduled_contact_id)
    )
    |> select([r], r.scheduled_contact_id)
    |> Repo.all()
    |> MapSet.new()
  end

  @spec reservations(binary(), binary(), DateTime.t(), DateTime.t(), keyword()) ::
          {[ProviderReservation.t()], boolean()}
  def reservations(org, mission, from, to, opts \\ []) do
    {entries, more?, _history_states} = reservation_page(org, mission, from, to, opts)
    {entries, more?}
  end

  @spec reservation_page(binary(), binary(), DateTime.t(), DateTime.t(), keyword()) ::
          {[ProviderReservation.t()], boolean(), %{binary() => binary()}}
  def reservation_page(org, mission, %DateTime{} = from, %DateTime{} = to, opts) do
    limit = Keyword.get(opts, :limit, @default_limit)

    org
    |> reservation_window(mission, from, to, opts)
    |> seek(opts, 0, dynamic([r], r.starts_at), dynamic([r], r.provider_reservation_id))
    |> order_by([r], [
      {^direction(opts), r.starts_at},
      {^direction(opts), fragment("? COLLATE \"C\"", r.provider_reservation_id)}
    ])
    |> page(
      opts,
      limit,
      reservation_history_state(),
      :provider_reservation_id,
      &ProviderReservationRow.to_domain/1
    )
  end

  @doc "Counts matching bookings over the whole window, independently of the page."
  def reservation_counts(org, mission, from, to, opts, now) do
    snapshot = reservation_snapshot()

    counts = %{
      booked: dynamic([], count()),
      in_contact:
        dynamic(
          [r],
          filter(
            count(r.spacecraft_id, :distinct),
            r.starts_at <= ^now and r.ends_at > ^now and
              (r.lifecycle_state == "active" or r.pass_phase == "pass") and
              r.lifecycle_state not in ^@dead
          )
        ),
      upcoming:
        dynamic([r], filter(count(), r.starts_at > ^now and r.lifecycle_state in ^@upcoming)),
      synthetic:
        dynamic(
          [],
          filter(
            count(),
            fragment(
              "COALESCE(?->'synthetic', ?->'extensions'->'synthetic') = 'true'::jsonb",
              ^snapshot,
              ^snapshot
            )
          )
        )
    }

    org
    |> reservation_window(mission, from, to, opts)
    |> select(^counts)
    |> Repo.one!()
  end

  defp reservation_window(org, mission, from, to, opts) do
    ProviderReservationRow
    |> where([r], r.organization_id == ^org and r.mission_id == ^mission)
    |> reservation_time(from, to, opts)
    |> spacecraft(Keyword.get(opts, :spacecraft_id))
    |> spacecraft_ids(Keyword.get(opts, :spacecraft_ids))
    |> keys(Keyword.get(opts, :keys))
    |> states(Keyword.get(opts, :states))
    |> station(Keyword.get(opts, :station_refs), reservation_station_ref())
    |> history_filter(opts, reservation_history_state())
  end

  defp reservation_time(query, from, to, opts) do
    if opts[:history] do
      where(query, [r], r.starts_at >= ^from and r.starts_at < ^to)
    else
      where(query, [r], r.starts_at < ^to and r.ends_at > ^from)
    end
  end

  @doc "Counts History buckets over the whole filtered window in one grouped query."
  def history_counts(org, mission, from, to, reservation_opts, hand_opts) do
    bookings = org |> reservation_window(mission, from, to, reservation_opts)
    entries = select(bookings, ^%{state: reservation_history_state()})

    entries
    |> with_hand_history(org, mission, from, to, hand_opts)
    |> subquery()
    |> group_by([entry], entry.state)
    |> select([entry], {entry.state, count()})
    |> Repo.all()
    |> Enum.into(Map.new(["not_started" | @history_states], &{&1, 0}))
  end

  defp with_hand_history(entries, _org, _mission, _from, _to, nil), do: entries

  defp with_hand_history(entries, org, mission, from, to, opts) do
    hand = org |> hand_window(mission, from, to, opts) |> select(^%{state: hand_history_state()})
    union_all(entries, ^hand)
  end

  defp reservation_history_state do
    dynamic(
      [r],
      fragment(
        """
        CASE
          WHEN ? = 'pending' THEN 'requested'
          WHEN ? = 'active' OR (? = 'confirmed' AND ? = 'pass') THEN 'in_contact'
          WHEN ? = 'completed' THEN 'ended'
          WHEN ? = 'abandoned_by_archive' THEN 'canceled'
          WHEN ? IN ('requesting', 'confirmed', 'rejected', 'canceling', 'canceled') THEN ?
          ELSE 'unknown'
        END
        """,
        r.lifecycle_state,
        r.lifecycle_state,
        r.lifecycle_state,
        r.pass_phase,
        r.lifecycle_state,
        r.lifecycle_state,
        r.lifecycle_state,
        r.lifecycle_state
      )
    )
  end

  defp reservation_snapshot do
    accepted = nonempty_object(dynamic([r], r.cadence_accepted_snapshot_document))
    confirmed = nonempty_object(dynamic([r], r.provider_confirmed_snapshot_document))
    requested = nonempty_object(dynamic([r], r.requested_snapshot_document))
    dynamic([], fragment("COALESCE(?, ?, ?)", ^accepted, ^confirmed, ^requested))
  end

  defp nonempty_object(document) do
    object = unwrapped(document)

    dynamic(
      [],
      fragment(
        "CASE WHEN jsonb_typeof(?) = 'object' THEN NULLIF(?, '{}'::jsonb) END",
        ^object,
        ^object
      )
    )
  end

  defp unwrapped(document),
    do: dynamic([], fragment("COALESCE(?->'value', ?)", ^document, ^document))

  defp text(document, key) do
    dynamic(
      [],
      fragment(
        "CASE WHEN jsonb_typeof(?->?) = 'string' THEN NULLIF(?->>?, '') END",
        ^document,
        type(^key, :string),
        ^document,
        type(^key, :string)
      )
    )
  end

  defp reservation_text(key) do
    snapshot_value = text(reservation_snapshot(), key)
    metadata_value = text(unwrapped(dynamic([r], r.metadata)), key)
    dynamic([], coalesce(^snapshot_value, ^metadata_value))
  end

  defp reservation_station_ref, do: reservation_text("ground_station_ref")

  @doc "Compact ordered facts for the findings query, without row decoration."
  def finding_bookings(org, mission, from, to) do
    station_ref = reservation_station_ref()
    antenna_ref = reservation_text("antenna_or_service_pool_ref")

    fields = %{
      id: dynamic([r], selected_as(r.provider_reservation_id, :id)),
      spacecraft_id: dynamic([r], selected_as(r.spacecraft_id, :spacecraft_id)),
      starts_at: dynamic([r], selected_as(r.starts_at, :starts_at)),
      ends_at: dynamic([r], selected_as(r.ends_at, :ends_at)),
      state: dynamic([r], selected_as(r.lifecycle_state, :state)),
      station_ref: dynamic([], selected_as(^station_ref, :station_ref)),
      antenna_ref: dynamic([], selected_as(^antenna_ref, :antenna_ref))
    }

    org
    |> reservation_window(mission, from, to, states: ~w(requesting pending confirmed active))
    |> select(^fields)
  end

  @doc "Station impact counts for the whole window and a bounded list of booking references."
  def station_impact(org, mission, station_id, from, to, live_states, lost_states, limit) do
    station = impact_station_ref()

    query =
      org
      |> reservation_window(mission, from, to, states: live_states ++ lost_states)
      |> where(^dynamic([], ^station == type(^station_id, :string)))

    counts =
      query
      |> select([r], %{
        spacecraft_count: count(r.spacecraft_id, :distinct),
        hit: filter(count(), r.lifecycle_state in ^live_states),
        lost: filter(count(), r.lifecycle_state in ^lost_states)
      })
      |> Repo.one!()

    rows =
      query
      |> order_by([r], asc: r.starts_at, asc: r.provider_reservation_id)
      |> select([r], %{
        provider_reservation_id: r.provider_reservation_id,
        spacecraft_id: r.spacecraft_id,
        contact_plan_id: r.contact_plan_id,
        contact_plan_version: r.contact_plan_version,
        lifecycle_state: r.lifecycle_state
      })
      |> limit(^(limit + 1))
      |> Repo.all()

    {counts, Enum.take(rows, limit), length(rows) > limit}
  end

  # Station impact uses the provider's last word, falling back to the request and metadata.
  defp impact_station_ref do
    dynamic(
      [r],
      fragment(
        "COALESCE(COALESCE(?->'value', ?)->>'ground_station_ref', COALESCE(?->'value', ?)->>'ground_station_ref', COALESCE(?->'value', ?)->>'ground_station_ref')",
        r.provider_confirmed_snapshot_document,
        r.provider_confirmed_snapshot_document,
        r.requested_snapshot_document,
        r.requested_snapshot_document,
        r.metadata,
        r.metadata
      )
    )
  end

  @doc """
  Hand-started contacts overlapping `[from, to)`, ordered by when they went live. A contact
  is open until its stop, completion or never-started close (metadata `stopped_at`,
  `completed_at`, `not_started.at`); a closed one without any of those ends when it was realized.
  Option `:endpoint_refs` narrows to contacts on any of those source endpoints (a spacecraft's).
  """
  @spec hand_started(binary(), binary(), DateTime.t(), DateTime.t(), keyword()) ::
          {[RealizedContact.t()], boolean(), %{binary() => binary()}}
  def hand_started(org, mission, %DateTime{} = from, %DateTime{} = to, opts \\ []) do
    limit = Keyword.get(opts, :limit, @default_limit)
    starts_at = hand_start()
    dir = direction(opts)
    id = dynamic([c], fragment("? COLLATE \"C\"", c.realized_contact_id))

    sort = [{dir, starts_at}, {dir, id}]

    org
    |> hand_window(mission, from, to, opts)
    |> seek(opts, 1, starts_at, dynamic([c], c.realized_contact_id))
    |> order_by(^sort)
    |> page(
      opts,
      limit,
      hand_history_state(),
      :realized_contact_id,
      &RealizedContactRow.to_domain/1
    )
  end

  @doc "Counts matching hand-started contacts over the whole window."
  def hand_count(_org, _mission, _from, _to, nil), do: 0

  def hand_count(org, mission, from, to, opts) do
    org |> hand_window(mission, from, to, opts) |> Repo.aggregate(:count)
  end

  defp hand_window(org, mission, from, to, opts) do
    starts_at = hand_start()
    station_ref = text(unwrapped(dynamic([c], c.metadata)), "ground_station_ref")

    RealizedContactRow
    |> where([c], c.organization_id == ^org and c.mission_id == ^mission)
    |> where([c], is_nil(c.scheduled_contact_id))
    |> hand_time(from, to, starts_at, opts)
    |> endpoints(Keyword.get(opts, :endpoint_refs))
    |> states(Keyword.get(opts, :states))
    |> station(Keyword.get(opts, :station_refs), station_ref)
    |> history_filter(opts, hand_history_state())
  end

  defp hand_time(query, from, to, starts_at, opts) do
    before_to = dynamic([], ^starts_at < type(^to, :utc_datetime_usec))
    query = where(query, ^before_to)

    if opts[:history] do
      where(query, ^dynamic([], ^starts_at >= type(^from, :utc_datetime_usec)))
    else
      query |> where([c], c.realized_at < ^to) |> hand_overlap(from)
    end
  end

  defp hand_overlap(query, from) do
    where(
      query,
      [c],
      fragment(
        "coalesce(COALESCE(?->'value', ?)->>'stopped_at', COALESCE(?->'value', ?)->>'completed_at', COALESCE(?->'value', ?)->'not_started'->>'at')::timestamptz AT TIME ZONE 'UTC'",
        c.metadata,
        c.metadata,
        c.metadata,
        c.metadata,
        c.metadata,
        c.metadata
      ) > ^from or
        (is_nil(
           fragment(
             "coalesce(COALESCE(?->'value', ?)->>'stopped_at', COALESCE(?->'value', ?)->>'completed_at', COALESCE(?->'value', ?)->'not_started'->>'at')",
             c.metadata,
             c.metadata,
             c.metadata,
             c.metadata,
             c.metadata,
             c.metadata
           )
         ) and (c.lifecycle_state in ^@open or c.realized_at >= ^from))
    )
  end

  defp hand_history_state do
    metadata = unwrapped(dynamic([c], c.metadata))

    dynamic(
      [c],
      fragment(
        """
        CASE
          WHEN ? = 'defined' THEN 'not_started'
          WHEN ? = 'stopped' AND jsonb_typeof(?->'not_started') = 'object' THEN 'not_started'
          WHEN ? = 'active' THEN 'in_contact'
          ELSE 'ended'
        END
        """,
        c.lifecycle_state,
        c.lifecycle_state,
        ^metadata,
        c.lifecycle_state
      )
    )
  end

  defp history_filter(query, opts, state) do
    case opts[:history_states] do
      nil -> query
      states -> where(query, ^dynamic([], ^state in type(^states, {:array, :string})))
    end
  end

  defp hand_start do
    dynamic(
      [c],
      fragment(
        "COALESCE((COALESCE(?->'value', ?)->'start_failure'->>'started_at')::timestamptz AT TIME ZONE 'UTC', ?)",
        c.metadata,
        c.metadata,
        c.realized_at
      )
    )
  end

  @doc "The newest reservation that booked this scheduled contact."
  @spec reservation_for_scheduled(binary(), binary(), binary()) ::
          {:ok, ProviderReservation.t()} | {:error, :provider_reservation_not_found}
  def reservation_for_scheduled(org, mission, scheduled_contact_id)
      when is_binary(org) and is_binary(mission) and is_binary(scheduled_contact_id) do
    ProviderReservationRow
    |> where(
      [r],
      r.organization_id == ^org and r.mission_id == ^mission and
        r.scheduled_contact_id == ^scheduled_contact_id
    )
    |> order_by([r], desc: r.inserted_at, desc: r.provider_reservation_id)
    |> limit(1)
    |> Repo.one()
    |> case do
      nil -> {:error, :provider_reservation_not_found}
      row -> {:ok, ProviderReservationRow.to_domain(row)}
    end
  end

  defp page(query, opts, limit, history_state, id_key, to_domain) do
    query = limit(query, ^(limit + 1))

    if opts[:history] do
      projection = %{row: dynamic([row], row), state: history_state}
      rows = query |> select(^projection) |> Repo.all()
      {kept, more} = Enum.split(rows, limit)
      entries = Enum.map(kept, &to_domain.(&1.row))
      states = Map.new(kept, &{Map.fetch!(&1.row, id_key), &1.state})
      {entries, more != [], states}
    else
      rows = Repo.all(query)
      {kept, more} = Enum.split(rows, limit)
      {Enum.map(kept, to_domain), more != [], %{}}
    end
  end

  defp direction(opts), do: if(Keyword.get(opts, :order) == :desc, do: :desc, else: :asc)

  defp spacecraft(query, nil), do: query
  defp spacecraft(query, id), do: where(query, [r], r.spacecraft_id == ^id)

  # A set of craft in SQL, so a read for a group's targets doesn't page the whole fleet's passes.
  defp spacecraft_ids(query, nil), do: query
  defp spacecraft_ids(query, ids), do: where(query, [r], r.spacecraft_id in ^ids)

  # Only these bookings: by reservation id or by the scheduled contact they were booked for
  # (R84: the passes that carry attention, or the ones asked for by id). One array each.
  defp keys(query, nil), do: query

  defp keys(query, %{reservation_ids: reservations, scheduled_contact_ids: contacts}),
    do:
      where(
        query,
        [r],
        r.provider_reservation_id in ^reservations or r.scheduled_contact_id in ^contacts
      )

  defp states(query, nil), do: query
  defp states(query, states), do: where(query, [r], r.lifecycle_state in ^states)

  defp station(query, nil, _station_ref), do: query
  defp station(query, refs, station_ref), do: where(query, ^dynamic([], ^station_ref in ^refs))

  defp seek(query, opts, kind, starts_at, id) do
    case Keyword.get(opts, :after) do
      nil ->
        query

      {at, cursor_id, cursor_kind} ->
        row = dynamic([], fragment("ROW(?, ? COLLATE \"C\")", ^starts_at, ^id))

        cursor =
          dynamic(
            [],
            fragment("ROW(?, ?)", type(^at, :utc_datetime_usec), type(^cursor_id, :string))
          )

        condition =
          case direction(opts) do
            :asc when kind > cursor_kind -> dynamic([], ^row >= ^cursor)
            :asc -> dynamic([], ^row > ^cursor)
            :desc when kind < cursor_kind -> dynamic([], ^row <= ^cursor)
            :desc -> dynamic([], ^row < ^cursor)
          end

        where(query, ^condition)
    end
  end

  defp endpoints(query, nil), do: query

  defp endpoints(query, refs),
    do: where(query, [c], fragment("? && ?", c.source_endpoint_refs, ^refs))
end
