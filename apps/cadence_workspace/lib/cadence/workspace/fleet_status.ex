defmodule Cadence.Workspace.FleetStatus do
  @moduledoc """
  Per-spacecraft operational state for a mission, plus fleet counts.

  A spacecraft's `state` is its worst condition, in precedence order
  `critical > caution > stale > nominal`. `never_heard` means no telemetry or
  alarm state has ever been received for it. Limit severities come from the runtime's latest alarm
  states (`AlarmLevel`: caution and critical; #451 T3d, it also counted the ground limit states);
  freshness comes from the newest receipt time across the spacecraft's current telemetry values
  and alarm states, judged against a server-side `stale_after_s`.

  **Cost (#798).** `load/3` never reads the mission's latest limit states or current values whole
  (200,000 of each at 1,000 spacecraft x 200 points: 4.8 s). The limit conditions per spacecraft are
  one row each in a summary the alarm-state writers keep (`SemanticObservations.FleetAlarms`, #871), each spacecraft's newest
  telemetry receipt comes from the current-value store, which keeps it as values are recorded
  (`CurrentValueStore.last_receipts/2`), and the durable history receipts come from a cache
  (`durable_receipts_ttl_ms`, 60 s) refreshed off the read's path. The number of queries is
  fixed (pinned in `fleet_status_database_test.exs`) however large the fleet is. `build/1` and
  `build_posture/1` stay the pure builders over raw events (tests), reduced to the same
  per-spacecraft facts.

  Fleet geometry (`plane`, `slot`, `phase_deg`) and `operational_phase` are
  read from spacecraft metadata until they become first-class fields.
  """

  alias Cadence.Attention.Issues.Contracts.Issue
  alias Cadence.Contacts.ReservationContactSummary
  alias Cadence.Fleet.Directory
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftMetadata
  alias Cadence.Fleet.SpacecraftTypes
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Platform.ReadMemo
  alias Cadence.Telemetry.Limits.Contracts.Event
  alias Cadence.Telemetry.Semantics.Contracts.AlarmLevel
  alias Cadence.Telemetry.TelemetryLatest
  alias Cadence.Telemetry.TelemetryReceipts
  alias Cadence.Workspace.FleetStatus.Page

  @limit_rank %{critical: 2, caution: 1, nominal: 0}

  @type state :: :critical | :caution | :stale | :nominal | :never_heard
  @type limit_state :: :critical | :caution | :nominal | :no_data

  @type spacecraft_row :: %{
          id: binary(),
          name: binary(),
          scid: integer() | nil,
          profile: %{id: binary(), name: binary() | nil, version: integer() | nil} | nil,
          plane: integer() | nil,
          slot: integer() | nil,
          phase_deg: number() | nil,
          operational_phase: binary() | nil,
          state: state(),
          limit_state: limit_state(),
          violating_points: non_neg_integer(),
          worst_point: map() | nil,
          last_received_at: DateTime.t() | nil,
          stale: boolean(),
          in_contact: boolean() | nil,
          next_aos_at: DateTime.t() | nil,
          last_los_at: DateTime.t() | nil
        }

  @doc "Loads and builds the fleet status for one mission."
  @spec load(binary(), binary(), keyword()) :: map()
  def load(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    {limits, received, telemetry} = live(organization_id, mission_id)

    assemble(%{
      contacts: ReservationContactSummary.contact_summary(organization_id, mission_id, now),
      spacecraft: Spacecraft.list_spacecraft(organization_id, mission_id),
      profiles: SpacecraftTypes.list_spacecraft_types(organization_id, mission_id),
      limits: limits,
      received: received,
      telemetry: telemetry,
      now: now,
      stale_after_s: Keyword.get_lazy(opts, :stale_after_s, &TelemetryLatest.stale_after_s/0)
    })
  end

  @doc """
  The fleet counts alone, `%{observed_at, telemetry, counts}` with `counts` of `total`,
  `critical`, `caution`, `stale`, `nominal` and `never_heard`: the same numbers as `load/3`'s, from
  the same inputs and rule, without loading or building the roster (the console top bar's posture,
  on `/counts`). The spacecraft are counted in SQL, and only the ids that have a receipt are
  classified (those not active are read as exceptions, `Spacecraft.inactive_ids_among/3`): a
  spacecraft with none is `never_heard` whatever its limits say, so it needs no row of its own.
  The number of statements is fixed.
  """
  @spec posture(binary(), binary(), keyword()) :: map()
  def posture(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) do
    {limits, received, telemetry} = live(organization_id, mission_id)

    posture_from(%{
      total: Spacecraft.count_mission_spacecraft(organization_id, mission_id),
      heard: heard(organization_id, mission_id, received),
      limits: limits,
      received: received,
      telemetry: telemetry,
      now: Keyword.get_lazy(opts, :now, &DateTime.utc_now/0),
      stale_after_s: Keyword.get_lazy(opts, :stale_after_s, &TelemetryLatest.stale_after_s/0)
    })
  end

  @doc """
  The spacecraft the freshness issues of the operator's queue name, without the roster:
  `%{stale_after_s, stale, never_heard}`. `stale` is one `%{plane, count, since, ids}` per plane of
  the spacecraft whose state is `stale`: how many, since when (the oldest last receipt) and the
  first `page_size` ids, the longest silent first. `never_heard` is the `%{count, ids}` of those
  never heard: how many, and the first `page_size` by SCID (option `:page_size`, default
  `Issue.member_page_size/0`). So neither a stale fleet nor a never-heard one costs a roster: the
  stale ones are grouped by plane, counted and paged in one statement (`Directory.grouped_by_plane/4`).
  Same rule and inputs as `load/3`'s rows.
  """
  @spec freshness(binary(), binary(), keyword()) :: %{
          stale_after_s: non_neg_integer(),
          stale: [
            %{
              plane: integer() | nil,
              count: pos_integer(),
              since: DateTime.t(),
              ids: [binary()]
            }
          ],
          never_heard: %{count: non_neg_integer(), ids: [binary()]}
        }
  def freshness(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    stale_after_s = Keyword.get_lazy(opts, :stale_after_s, &TelemetryLatest.stale_after_s/0)
    page_size = Keyword.get(opts, :page_size, Issue.member_page_size())
    {limits, received, _telemetry} = live(organization_id, mission_id)

    stale =
      organization_id
      |> heard(mission_id, received)
      |> Enum.filter(fn id ->
        condition(Map.get(limits, id), Map.fetch!(received, id), now, stale_after_s).state ==
          :stale
      end)
      |> Enum.map(&{&1, Map.fetch!(received, &1)})

    %{
      stale_after_s: stale_after_s,
      stale: Directory.grouped_by_plane(organization_id, mission_id, stale, page_size),
      never_heard:
        Spacecraft.active_excluding_page(
          organization_id,
          mission_id,
          Map.keys(received),
          page_size
        )
    }
  end

  @doc """
  `load/3`'s rows for the active spacecraft among `spacecraft_ids` only: what a queue member says
  of a craft it names, read for those ids and not for the fleet. Without contact facts, unless the
  option `contacts: true` adds them (`in_contact`, `next_aos_at`, `last_los_at`, the mission's
  booked reservations of those ids).
  """
  @spec rows_for(binary(), binary(), [binary()], keyword()) :: [spacecraft_row()]
  def rows_for(organization_id, mission_id, spacecraft_ids, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    stale_after_s = Keyword.get_lazy(opts, :stale_after_s, &TelemetryLatest.stale_after_s/0)
    {limits, received, _telemetry} = live(organization_id, mission_id)

    {:ok, craft} =
      Spacecraft.fetch_spacecrafts_in_batches(organization_id, mission_id, spacecraft_ids)

    profiles =
      organization_id
      |> SpacecraftTypes.list_spacecraft_types(mission_id)
      |> Map.new(&{&1.spacecraft_type_id, &1})

    contacts =
      if Keyword.get(opts, :contacts, false),
        do:
          ReservationContactSummary.for_spacecraft(
            organization_id,
            mission_id,
            spacecraft_ids,
            now
          )

    craft
    |> Map.values()
    |> Enum.reject(&Spacecraft.archived?/1)
    |> Enum.map(fn %Spacecraft{spacecraft_id: id} = spacecraft ->
      spacecraft
      |> row(profiles, Map.get(limits, id), Map.get(received, id), now, stale_after_s)
      |> with_contact(contacts, id)
    end)
    |> Enum.sort_by(&sort_key/1)
  end

  @doc """
  One worst-first page of the fleet and its envelope, without building the roster (R73, QA-5001):
  `%{observed_at, stale_after_s, telemetry, last_received_at, counts, planes, spacecraft, matched,
  matched_counts, next_cursor}`. Each spacecraft with a live fact is judged once (`condition/4`,
  DEC-R47-2) and Fleet gets its rank; one statement (`Spacecraft.fleet_page/5`) orders, filters,
  counts and cuts, and only the page's rows are built. `counts` are the mission's (with the contact
  counts of `load/3`), `matched_counts` those of the filter (nil `in_contact` when contacts are not
  tracked). Options are `Page`'s: `:limit` (required), `:cursor`, the filters, `:now`,
  `:stale_after_s`.
  """
  @spec page(binary(), binary(), keyword()) :: {:ok, map()} | {:error, :invalid_cursor}
  def page(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) do
    with {:ok, after_key} <- Page.decode(Keyword.get(opts, :cursor)) do
      limit = Keyword.fetch!(opts, :limit)
      now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
      stale_after_s = Keyword.get_lazy(opts, :stale_after_s, &TelemetryLatest.stale_after_s/0)
      {limits, received, telemetry} = live(organization_id, mission_id)

      mission_contact =
        ReservationContactSummary.mission_contact(organization_id, mission_id, now)

      facts = facts(limits, received, mission_contact.in_contact, now, stale_after_s)

      result =
        Spacecraft.fleet_page(organization_id, mission_id, facts, fleet_filter(opts),
          after: after_key,
          limit: limit
        )

      profiles =
        organization_id
        |> SpacecraftTypes.list_spacecraft_types(mission_id)
        |> Map.new(&{&1.spacecraft_type_id, &1})

      contacts = page_contacts(organization_id, mission_id, mission_contact, result.rows, now)

      rows =
        for %{spacecraft: %Spacecraft{spacecraft_id: id} = craft} <- result.rows do
          craft
          |> row(profiles, Map.get(limits, id), Map.get(received, id), now, stale_after_s)
          |> with_contact(contacts, id)
        end

      {:ok,
       %{
         observed_at: now,
         stale_after_s: stale_after_s,
         telemetry: telemetry,
         last_received_at: result.last_received_at,
         counts:
           result.all
           |> Map.put(:in_contact, contact_count(mission_contact, result.all))
           |> Map.put(:passes_next_2h, mission_contact.passes_next_2h),
         planes: result.planes,
         spacecraft: rows,
         matched: result.matched.total,
         matched_counts:
           Map.put(result.matched, :in_contact, contact_count(mission_contact, result.matched)),
         next_cursor: result.next_after && Page.encode(result.next_after)
       }}
    end
  end

  @doc """
  The ids the filters keep, worst first, at most `limit`: `{ids, truncated?}`. The same facts and
  statement as `page/3`, ids only.
  """
  @spec ids(binary(), binary(), keyword(), pos_integer()) :: {[binary()], boolean()}
  def ids(organization_id, mission_id, opts, limit)
      when is_binary(organization_id) and is_binary(mission_id) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    stale_after_s = Keyword.get_lazy(opts, :stale_after_s, &TelemetryLatest.stale_after_s/0)
    {limits, received, _telemetry} = live(organization_id, mission_id)
    mission_contact = ReservationContactSummary.mission_contact(organization_id, mission_id, now)
    facts = facts(limits, received, mission_contact.in_contact, now, stale_after_s)
    Spacecraft.fleet_ids(organization_id, mission_id, facts, fleet_filter(opts), limit)
  end

  @doc """
  The layout read: `%{observed_at, spacecraft}`, a row of `load/3`'s shape for every active
  spacecraft, from one statement that reads only what the matrix draws (`Spacecraft.fleet_layout/2`)
  and the live facts in memory. No profiles, commands or limits are read. It is the one read that
  legitimately returns the whole fleet, in plane and slot order.
  """
  @spec layout(binary(), binary(), keyword()) :: %{
          observed_at: DateTime.t(),
          spacecraft: [spacecraft_row()]
        }
  def layout(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)
    stale_after_s = Keyword.get_lazy(opts, :stale_after_s, &TelemetryLatest.stale_after_s/0)
    {limits, received, _telemetry} = live(organization_id, mission_id)
    mission_contact = ReservationContactSummary.mission_contact(organization_id, mission_id, now)
    contacts = in_contact_facts(mission_contact)

    rows =
      organization_id
      |> Spacecraft.fleet_layout(mission_id)
      |> Enum.map(fn %Spacecraft{spacecraft_id: id} = craft ->
        craft
        |> row(%{}, Map.get(limits, id), Map.get(received, id), now, stale_after_s)
        |> with_contact(contacts, id)
      end)
      |> Enum.sort_by(&sort_key/1)

    %{observed_at: now, spacecraft: rows}
  end

  # What Fleet orders and counts by: per spacecraft with a live fact, the rank of its state, its
  # violating points, whether it is fresh and when it was last heard. Spacecraft without one are
  # never heard.
  defp facts(limits, received, in_contact, now, stale_after_s) do
    ids = limits |> Map.keys() |> Enum.concat(Map.keys(received)) |> Enum.uniq()

    judged =
      for id <- ids do
        at = Map.get(received, id)
        limit = Map.get(limits, id)
        condition = condition(limit, at, now, stale_after_s)

        {id, Page.rank(condition.state), if(limit, do: limit.violating, else: 0),
         not is_nil(at) and not condition.stale, at}
      end

    %{
      ids: Enum.map(judged, &elem(&1, 0)),
      rank: Enum.map(judged, &elem(&1, 1)),
      violating: Enum.map(judged, &elem(&1, 2)),
      fresh: Enum.map(judged, &elem(&1, 3)),
      received_at: Enum.map(judged, &elem(&1, 4)),
      in_contact: in_contact
    }
  end

  # The contact facts a page's rows carry: the mission's in-contact set (one aggregate) and the
  # next AOS and last LOS of the page's own spacecraft (R104, QA-7302).
  defp page_contacts(_org, _mission, %{tracked?: false}, _rows, _now),
    do: %{tracked?: false, by_spacecraft: %{}}

  defp page_contacts(org, mission, _mission_contact, rows, now) do
    ids = for %{spacecraft: %Spacecraft{spacecraft_id: id}} <- rows, do: id
    ReservationContactSummary.for_spacecraft(org, mission, ids, now)
  end

  # The layout draws who is in contact and nothing of next AOS or last LOS.
  defp in_contact_facts(%{tracked?: false}), do: %{tracked?: false, by_spacecraft: %{}}

  defp in_contact_facts(%{in_contact: ids}) do
    %{
      tracked?: true,
      by_spacecraft: Map.new(ids, &{&1, %{in_contact: true, next_aos_at: nil, last_los_at: nil}})
    }
  end

  defp fleet_filter(opts) do
    opts
    |> Keyword.take([:plane, :profile, :q, :contact, :ids])
    |> Keyword.merge(
      case Keyword.get(opts, :state) do
        nil -> []
        states -> [rank_in: Enum.map(states, &Page.rank/1)]
      end
    )
  end

  defp contact_count(%{tracked?: false}, _counts), do: nil
  defp contact_count(_contacts, counts), do: counts.in_contact

  # The live facts (`TelemetryReceipts.live/2`), shared by the reads of one attention load.
  defp live(organization_id, mission_id) do
    {:ok, live} =
      ReadMemo.fetch({__MODULE__, :live, organization_id, mission_id}, fn ->
        {:ok, TelemetryReceipts.live(organization_id, mission_id)}
      end)

    live
  end

  # The ids with a receipt that are active spacecraft of the mission: the exceptions are read, not
  # the fleet.
  defp heard(organization_id, mission_id, received) do
    inactive =
      organization_id
      |> Spacecraft.inactive_ids_among(mission_id, Map.keys(received))
      |> MapSet.new()

    for {id, _at} <- received, not MapSet.member?(inactive, id), do: id
  end

  @doc "Pure builder for `posture/3`: `build/1`'s inputs (profiles and contacts aren't used)."
  @spec build_posture(map()) :: map()
  def build_posture(%{spacecraft: spacecraft} = input) do
    received = received(input)

    posture_from(
      Map.merge(input, %{
        total: length(spacecraft),
        heard:
          for(%Spacecraft{spacecraft_id: id} <- spacecraft, is_map_key(received, id), do: id),
        limits: limit_facts(Map.get(input, :limit_states, [])),
        received: received,
        telemetry: telemetry(input)
      })
    )
  end

  # `total` spacecraft, of which the `heard` ids (active, with a receipt) are judged by their
  # limits and how old their receipt is; the rest were never heard.
  defp posture_from(%{total: total, heard: heard, now: now, stale_after_s: stale_after_s} = input) do
    states =
      Enum.frequencies_by(heard, fn id ->
        condition(Map.get(input.limits, id), Map.fetch!(input.received, id), now, stale_after_s).state
      end)

    %{
      observed_at: now,
      telemetry: input.telemetry,
      counts: %{
        total: total,
        critical: Map.get(states, :critical, 0),
        caution: Map.get(states, :caution, 0),
        stale: Map.get(states, :stale, 0),
        nominal: Map.get(states, :nominal, 0),
        never_heard: max(total - length(heard), 0)
      }
    }
  end

  @doc "Pure builder; see `load/3` for the inputs."
  @spec build(map()) :: map()
  def build(input) do
    assemble(
      Map.merge(input, %{
        limits: limit_facts(Map.get(input, :limit_states, [])),
        received: received(input),
        telemetry: telemetry(input)
      })
    )
  end

  # The rows and counts from per-spacecraft limit facts and receipts (`load/3`'s inputs, or
  # `build/1`'s events reduced to the same shape).
  defp assemble(%{spacecraft: spacecraft, now: now, stale_after_s: stale_after_s} = input) do
    profiles = Map.new(Map.get(input, :profiles, []), &{&1.spacecraft_type_id, &1})

    contacts =
      Map.get(input, :contacts, %{tracked?: false, passes_next_2h: nil, by_spacecraft: %{}})

    rows =
      spacecraft
      |> Enum.map(fn %Spacecraft{} = craft ->
        row(
          craft,
          profiles,
          Map.get(input.limits, craft.spacecraft_id),
          Map.get(input.received, craft.spacecraft_id),
          now,
          stale_after_s
        )
        |> Map.merge(contact(contacts, craft.spacecraft_id))
      end)
      |> Enum.sort_by(&sort_key/1)

    %{
      observed_at: now,
      stale_after_s: stale_after_s,
      # :degraded when the durable history store didn't answer in time (see `TelemetryReceipts`).
      telemetry: input.telemetry,
      last_received_at: rows |> Enum.map(& &1.last_received_at) |> max_datetime(),
      counts: Map.merge(counts(rows), contact_counts(contacts, rows)),
      # The planes the fleet flies, ascending: the plane filter's choices without the roster.
      planes:
        rows |> Enum.map(& &1.plane) |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.sort(),
      spacecraft: rows
    }
  end

  # Per-spacecraft limit facts from the latest limit states themselves (the pure builders' input;
  # `FleetAlarms` produces the same shape in the database).
  defp limit_facts(limit_states) do
    limit_states
    |> Enum.group_by(& &1.spacecraft_id)
    |> Map.new(fn {id, events} ->
      violating = Enum.filter(events, & &1.violation)

      {id,
       %{
         limit_state: worst_limit_state(events),
         violating: length(violating),
         worst: worst_violating(violating)
       }}
    end)
  end

  defp worst_violating([]), do: nil

  defp worst_violating(violating) do
    Enum.max_by(violating, fn event ->
      {Map.fetch!(@limit_rank, severity(event)),
       event.receipt_time && DateTime.to_unix(event.receipt_time, :microsecond)}
    end)
  end

  defp received(input) do
    latest_receipts(
      Map.get(input, :samples, []),
      Map.get(input, :limit_states, []),
      input
      |> Map.get(:durable, %{})
      |> Map.get(:receipts, Map.get(input, :durable_receipts, %{}))
    )
  end

  defp telemetry(input), do: input |> Map.get(:durable, %{}) |> Map.get(:telemetry, :ok)

  # One spacecraft's condition: what both the rows and the posture count (counts/1).
  defp condition(limits, last_received_at, now, stale_after_s) do
    limit_state = if limits, do: limits.limit_state, else: :no_data
    stale = stale?(last_received_at, now, stale_after_s)

    %{
      state: state(limit_state, last_received_at, stale),
      limit_state: limit_state,
      last_received_at: last_received_at,
      stale: stale
    }
  end

  defp row(craft, profiles, limits, last_received_at, now, stale_after_s) do
    metadata = craft.metadata || %{}
    condition = condition(limits, last_received_at, now, stale_after_s)

    %{
      id: craft.spacecraft_id,
      name: craft.display_name,
      scid: craft.scid,
      profile: profile(craft, profiles),
      plane: SpacecraftMetadata.integer(metadata, "plane"),
      slot: SpacecraftMetadata.integer(metadata, "slot"),
      phase_deg: SpacecraftMetadata.phase_deg(metadata),
      operational_phase: SpacecraftMetadata.string(metadata, "operational_phase"),
      state: condition.state,
      limit_state: condition.limit_state,
      violating_points: if(limits, do: limits.violating, else: 0),
      worst_point: worst_point(limits),
      last_received_at: condition.last_received_at,
      stale: condition.stale
    }
  end

  defp with_contact(row, nil, _id), do: row
  defp with_contact(row, contacts, id), do: Map.merge(row, contact(contacts, id))

  # Contact facts come from booked reservations; without any, they're not tracked (nil).
  defp contact(%{tracked?: false}, _id),
    do: %{in_contact: nil, next_aos_at: nil, last_los_at: nil}

  defp contact(%{by_spacecraft: by_spacecraft}, id) do
    Map.get(by_spacecraft, id, %{in_contact: false, next_aos_at: nil, last_los_at: nil})
  end

  defp contact_counts(%{tracked?: false}, _rows), do: %{in_contact: nil, passes_next_2h: nil}

  defp contact_counts(contacts, rows) do
    %{in_contact: Enum.count(rows, & &1.in_contact), passes_next_2h: contacts.passes_next_2h}
  end

  defp state(_limit_state, nil, _stale), do: :never_heard
  defp state(:critical, _received, _stale), do: :critical
  defp state(:caution, _received, _stale), do: :caution
  defp state(_limit_state, _received, true), do: :stale
  defp state(_limit_state, _received, false), do: :nominal

  defp stale?(nil, _now, _stale_after_s), do: false
  defp stale?(received, now, stale_after_s), do: DateTime.diff(now, received) > stale_after_s

  defp worst_limit_state([]), do: :no_data

  defp worst_limit_state(limit_states) do
    limit_states
    |> Enum.map(&severity/1)
    |> Enum.max_by(&Map.fetch!(@limit_rank, &1))
  end

  defp severity(%Event{normalized_state: :red}), do: :critical
  defp severity(%Event{normalized_state: :yellow}), do: :caution
  defp severity(%Event{}), do: :nominal

  defp worst_point(nil), do: nil
  defp worst_point(%{worst: nil}), do: nil

  # A live monitoring alarm: the latest state row carries the parameter and its state, not the value
  # that raised it (that is on the alarm episode), so `value` is null and `raw_limit_state` (the
  # ground-limit vocabulary) is too.
  defp worst_point(%{worst: %{source: :catalog_monitoring} = alarm}) do
    %{
      source: :catalog_monitoring,
      point_id: alarm.parameter_id,
      point_name: alarm.parameter_id,
      value: nil,
      limit_state: alarm_severity(alarm.effective_state),
      raw_limit_state: nil,
      received_at: alarm.receipt_time,
      evaluated_at: nil
    }
  end

  defp worst_point(%{worst: %Event{} = event} = limits) do
    %{
      source: :ground_limit,
      point_id: event.point_id,
      point_name: event.point_name,
      value: event.evaluated_value,
      limit_state: severity(event),
      raw_limit_state: event.limit_state && to_string(event.limit_state),
      received_at: event.receipt_time,
      evaluated_at: Map.get(limits, :worst_evaluated_at)
    }
  end

  defp alarm_severity(state),
    do: if(AlarmLevel.level(state) == :critical, do: :critical, else: :caution)

  defp latest_receipts(samples, limit_states, durable) do
    sample_times = Enum.map(samples, fn %Sample{} = s -> {s.spacecraft_id, s.receipt_time} end)
    limit_times = Enum.map(limit_states, fn %Event{} = e -> {e.spacecraft_id, e.receipt_time} end)

    (sample_times ++ limit_times ++ Map.to_list(durable))
    |> Enum.reject(fn {id, at} -> is_nil(id) or is_nil(at) end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {id, times} -> {id, max_datetime(times)} end)
  end

  defp max_datetime(datetimes) do
    case Enum.reject(datetimes, &is_nil/1) do
      [] -> nil
      present -> Enum.max(present, DateTime)
    end
  end

  defp profile(%Spacecraft{spacecraft_type_id: nil}, _profiles), do: nil

  defp profile(%Spacecraft{} = craft, profiles) do
    name =
      case Map.get(profiles, craft.spacecraft_type_id) do
        %SpacecraftType{display_name: name} -> name
        nil -> nil
      end

    %{id: craft.spacecraft_type_id, name: name, version: craft.spacecraft_type_version}
  end

  @doc """
  The counts of any rows (a filter's, R66): `counts/1`'s plus `in_contact`, which is nil when the
  rows carry no contact fact (contacts are not tracked) and the count of rows in contact otherwise.
  The mission-wide `passes_next_2h` and `critical_delta_1h` are not per filter and are not here.
  """
  @spec counts_of([spacecraft_row()]) :: map()
  def counts_of(rows) do
    tracked? = rows == [] or Enum.any?(rows, &(not is_nil(&1.in_contact)))

    Map.put(
      counts(rows),
      :in_contact,
      if(tracked?, do: Enum.count(rows, &(&1.in_contact == true)))
    )
  end

  defp counts(rows) do
    frequencies = Enum.frequencies_by(rows, & &1.state)

    %{
      total: length(rows),
      critical: Map.get(frequencies, :critical, 0),
      caution: Map.get(frequencies, :caution, 0),
      stale: Map.get(frequencies, :stale, 0),
      nominal: Map.get(frequencies, :nominal, 0),
      never_heard: Map.get(frequencies, :never_heard, 0),
      fresh: Enum.count(rows, &(not is_nil(&1.last_received_at) and not &1.stale))
    }
  end

  defp sort_key(row),
    do: {row.plane || :infinity, row.slot || :infinity, row.scid || :infinity, row.name}
end
