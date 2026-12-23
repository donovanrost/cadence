defmodule Cadence.Contacts.ContactStations.QueueSource do
  @moduledoc """
  Contact issues of the operator's queue (an attention source of the contacts area; BACKLOG §8; ux
  U11 as amended by U35):

    * `missed_pass`: one issue per spacecraft with a `missed` or `failed` pass result (S9) whose
      planned AOS is inside the lookback (`config :cadence_attention, :action_queue_failure_lookback_s`,
      a day by default). **P1** when the spacecraft has no booked contact within
      `missed_pass_horizon_s/0` (or none is known), **P2** otherwise, due at the next booked contact.
      The horizon is a stand-in for a contact requirement's maximum gap, which isn't modelled yet.
    * `station`: one issue per ground station with an outage, maintenance or degraded window (S7)
      overlapping booked passes in the next 24 h. **P1** when an affected pass starts within 2 h or is
      in progress (the U31/U33 clock), **P2** otherwise, due at the first affected pass.

  The wire keys are `fields`: `missed_passes` and `next_contact`, or `station_issue`. `meta/1` carries
  `missed_pass_horizon_s`.
  """

  @behaviour Cadence.Attention.Issues.Contracts.Source

  require Logger

  alias Cadence.Attention.Issues.Contracts.{Issue, Query}
  alias Cadence.Contacts.{Passes, PassReview}
  alias Cadence.GroundNetwork.GroundStations

  @source "contact_stations"
  @default_lookback_s 86_400
  # U35: until a contact requirement carries a maximum gap.
  @missed_pass_horizon_s 6 * 3_600
  @station_horizon_s 24 * 3_600
  @next_contact_lookahead_s 7 * 86_400
  @p1_window_s 2 * 3_600
  @booked ~w(confirmed active)

  @doc "How far ahead a booked contact keeps a missed pass at P2 (seconds)."
  @spec missed_pass_horizon_s() :: pos_integer()
  def missed_pass_horizon_s, do: @missed_pass_horizon_s

  @impl true
  def source, do: @source

  @impl true
  def actions, do: []

  @impl true
  def meta(%Query{}), do: %{missed_pass_horizon_s: @missed_pass_horizon_s}

  @impl true
  def issues(%Query{} = query) do
    org = query.organization_id
    now = query.now
    missed = missed_rows(query)

    missed(query, missed, upcoming(org, query.mission_id, now, missed)) ++
      stations(org, query.mission_id, now)
  end

  # -- missed passes -----------------------------------------------------------

  defp missed_rows(%Query{} = query) do
    from = DateTime.add(query.now, -lookback_s())
    filters = %{outcome: ["missed", "failed"], limit: 500}

    case PassReview.rows(query.scope, query.mission_id, from, query.now, filters) do
      {:ok, %{rows: rows}} -> rows
      _forbidden -> []
    end
  end

  # The next booked passes of the spacecraft that missed one, and of no other (QA-2213): the
  # read follows the problem, not the fleet. Read whole (no 500-pass cut), without the listener
  # decoration the queue never shows.
  defp upcoming(_org, _mission_id, _now, []), do: []

  defp upcoming(org, mission_id, now, rows) do
    ids = rows |> Enum.map(& &1.spacecraft.id) |> Enum.uniq()

    booked_passes(org, mission_id, now, DateTime.add(now, @next_contact_lookahead_s), %{
      spacecraft_ids: ids
    })
  end

  defp booked_passes(org, mission_id, from, to, filters) do
    case Passes.load_all(
           org,
           mission_id,
           from,
           to,
           Map.merge(filters, %{states: @booked, overlap: false})
         ) do
      {:ok, passes} ->
        passes

      {:error, :truncated} ->
        Logger.warning(
          "contact_stations queue source: passes read truncated; mission #{mission_id}"
        )

        []
    end
  end

  defp missed(%Query{} = query, rows, upcoming) do
    now = query.now

    case rows do
      [_ | _] ->
        next = next_contacts(upcoming, now)

        rows
        |> Enum.group_by(& &1.spacecraft.id)
        |> Enum.map(fn {spacecraft_id, missed} ->
          missed_issue(spacecraft_id, missed, Map.get(next, spacecraft_id), now)
        end)

      [] ->
        []
    end
  end

  defp lookback_s,
    do:
      Application.get_env(
        :cadence_attention,
        :action_queue_failure_lookback_s,
        @default_lookback_s
      )

  defp missed_issue(spacecraft_id, missed, next, now) do
    missed = Enum.sort_by(missed, & &1.planned_aos, {:desc, DateTime})
    p1? = is_nil(next) or seconds_until(next.starts_at, now) > @missed_pass_horizon_s
    id = "missed_pass:#{spacecraft_id}"

    %Issue{
      source: @source,
      key: id,
      id: id,
      kind: :missed_pass,
      priority: if(p1?, do: 1, else: 2),
      state: if(p1?, do: :critical, else: :caution),
      cause_key: id,
      since: hd(missed).planned_aos,
      due_at: next && next.starts_at,
      count: length(missed),
      spacecraft_ids: [spacecraft_id],
      fields: %{
        missed_passes:
          Enum.map(missed, fn row ->
            %{
              reservation_id: row.id,
              station: row.station,
              planned_aos: row.planned_aos,
              outcome: row.outcome,
              cause: row.cause,
              owner: row.owner
            }
          end),
        next_contact:
          next && %{reservation_id: next.id, station: next.station, aos: next.starts_at}
      }
    }
  end

  defp next_contacts(upcoming, now) do
    upcoming
    |> Enum.filter(&(DateTime.compare(&1.starts_at, now) == :gt))
    |> Enum.sort_by(& &1.starts_at, DateTime)
    |> Enum.reduce(%{}, fn pass, acc -> Map.put_new(acc, pass.spacecraft_id, pass) end)
  end

  # -- stations ----------------------------------------------------------------

  # Only when a station has a window in the next day, and then the passes of that day.
  defp stations(org, mission_id, now) do
    until = DateTime.add(now, @station_horizon_s)

    case GroundStations.planning_windows(org, mission_id, now, until) do
      windows when map_size(windows) == 0 ->
        []

      windows ->
        sources = blocking_sources(org, mission_id, now, until)

        in_horizon =
          org
          |> booked_passes(mission_id, now, until, %{})
          |> Enum.filter(
            &(DateTime.compare(&1.starts_at, until) == :lt and
                DateTime.compare(&1.ends_at, now) == :gt)
          )

        Enum.flat_map(windows, fn {station_id, station_windows} ->
          passes = Enum.filter(in_horizon, &(&1.station.id == station_id))
          station_issue(station_id, station_windows, passes, sources, now)
        end)
    end
  end

  defp station_issue(station_id, windows, passes, sources, now) do
    affected =
      passes
      |> Enum.filter(&GroundStations.windows_overlap?(windows, &1.starts_at, &1.ends_at))
      |> Enum.sort_by(& &1.starts_at, DateTime)

    case affected do
      [] ->
        []

      [first | _] ->
        window = GroundStations.windows_overlap?(windows, first.starts_at, first.ends_at)
        p1? = Enum.any?(affected, &soon_or_flying?(&1, now))
        id = "station:#{station_id}"

        [
          %Issue{
            source: @source,
            key: id,
            id: id,
            kind: :station,
            priority: if(p1?, do: 1, else: 2),
            state: if(p1?, do: :critical, else: :caution),
            cause_key: id,
            since: window.starts_at,
            due_at: first.starts_at,
            count: length(affected),
            spacecraft_ids: affected |> Enum.map(& &1.spacecraft_id) |> Enum.uniq(),
            fields: %{
              station_issue: %{
                station: first.station,
                window: %{
                  id: window.window_id,
                  kind: window.kind,
                  starts_at: window.starts_at,
                  ends_at: window.ends_at,
                  source: Map.get(sources, window.window_id)
                },
                affected:
                  Enum.map(affected, fn pass ->
                    %{
                      reservation_id: pass.id,
                      spacecraft_id: pass.spacecraft_id,
                      aos: pass.starts_at
                    }
                  end)
              }
            }
          }
        ]
    end
  end

  defp soon_or_flying?(pass, now),
    do:
      seconds_until(pass.starts_at, now) <= @p1_window_s and
        DateTime.compare(pass.ends_at, now) == :gt

  defp blocking_sources(org, mission_id, from, to) do
    org
    |> GroundStations.blocking_windows(mission_id, from, to)
    |> Map.values()
    |> List.flatten()
    |> Map.new(&{&1.window_id, &1.source})
  end

  defp seconds_until(at, now), do: DateTime.diff(at, now, :second)
end
