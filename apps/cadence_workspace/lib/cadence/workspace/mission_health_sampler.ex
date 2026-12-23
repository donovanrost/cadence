defmodule Cadence.Workspace.MissionHealthSampler do
  @moduledoc """
  Produces contact-aware telemetry and commanding health metrics.

  Silence is only classified as unavailable when a live realized contact
  explicitly expects downlink telemetry.

  The sample is bounded (R60, QA-CPA01): per mission it asks Contacts and Commanding for their
  health samples (`Schedule.health_sample/2`, `Queue.health_sample/4`), which read the open set
  and the last `@seen_retention_seconds` (the window the sampler already dedups over), never the
  mission's contact and command history.
  """

  use GenServer

  alias Cadence.Commanding.Queue
  alias Cadence.Contacts.Schedule
  alias Cadence.Fleet.MissionControl
  alias Cadence.MissionRuntime.Engine
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Observability
  alias Cadence.Telemetry.Query

  @default_freshness_grace_seconds 30
  @default_interval_ms 15_000
  @seen_retention_seconds 86_400

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(opts) do
    state = %{
      command_sample_fun: Keyword.get(opts, :command_sample_fun, &command_sample/4),
      contacts_fun: Keyword.get(opts, :contacts_fun, &contacts/2),
      freshness_grace_seconds:
        Keyword.get(opts, :freshness_grace_seconds, @default_freshness_grace_seconds),
      interval_ms: Keyword.get(opts, :interval_ms, @default_interval_ms),
      latest_values_fun: Keyword.get(opts, :latest_values_fun, &latest_values/1),
      organization_id_fun:
        Keyword.get(opts, :organization_id_fun, &Missions.organization_id_for_mission/1),
      mission_ids_fun: Keyword.get(opts, :mission_ids_fun, &active_mission_ids/0),
      now_fun: Keyword.get(opts, :now_fun, &DateTime.utc_now/0),
      reporter: Keyword.get(opts, :reporter, Observability.metrics_reporter()),
      seen_command_deadlines: %{},
      seen_realized_contacts: %{}
    }

    send(self(), :sample)
    {:ok, state}
  end

  @impl true
  def handle_info(:sample, state) do
    schedule_sample(state.interval_ms)
    now = state.now_fun.()

    state =
      state
      |> prune_seen(now)
      |> sample_missions(now)
      |> sample_runtime_generations()

    {:noreply, state}
  end

  defp sample_missions(state, now) do
    Enum.reduce(state.mission_ids_fun.(), state, fn mission_id, acc ->
      sample_mission(acc, mission_id, now)
    end)
  rescue
    _exception -> state
  end

  # Director 11-17 (U91): per ACTIVE mission, desired vs applied generation, so a runtime that
  # can't admit its generation alerts (devops: desired - applied != 0 for 2 min). Its own mission
  # list, not the running ones: a mission whose runtime isn't running is the case to see.
  defp sample_runtime_generations(state) do
    for gauge <- MissionControl.runtime_gauges() do
      attributes = %{"cadence.mission.id" => gauge.mission_id}
      record(state, "cadence.mission_runtime.desired_generation", gauge.desired, attributes)
      record(state, "cadence.mission_runtime.applied_generation", gauge.applied, attributes)
      record(state, "cadence.mission_runtime.admitted", gauge.admitted, attributes)
    end

    state
  rescue
    _exception -> state
  end

  defp sample_mission(state, mission_id, now) do
    contacts = state.contacts_fun.(mission_id, window_start(now))
    expected_count = contacts.expected_live_downlink
    expected? = expected_count > 0
    mission_attributes = %{"cadence.mission.id" => mission_id}

    record(state, "cadence.telemetry.expected", boolean_number(expected?), mission_attributes)

    record(
      state,
      "cadence.contact.expected",
      expected_count,
      mission_attributes
    )

    freshness_seconds =
      state.latest_values_fun.(mission_id)
      |> newest_receipt_time()
      |> age_seconds(now)

    if is_number(freshness_seconds) do
      record(state, "cadence.telemetry.freshness", freshness_seconds, mission_attributes)
    end

    if expected? do
      outcome =
        if is_number(freshness_seconds) and
             freshness_seconds <= state.freshness_grace_seconds,
           do: "met",
           else: "missed"

      record(
        state,
        "cadence.telemetry.availability.interval",
        1,
        Map.put(mission_attributes, "outcome", outcome)
      )
    end

    state = sample_commands(state, state.organization_id_fun.(mission_id), mission_id, now)
    sample_contact_realizations(state, mission_id, contacts.realizations, now)
  rescue
    _exception -> state
  end

  defp sample_commands(state, nil, _mission_id, _now), do: state

  defp sample_commands(state, organization_id, mission_id, now) do
    sample = state.command_sample_fun.(organization_id, mission_id, now, window_start(now))
    attributes = %{"cadence.mission.id" => mission_id}

    record(state, "cadence.commanding.queue.pending", sample.pending, attributes)

    sample.oldest_eligible_enqueued_at
    |> age_seconds(now)
    |> case do
      age when is_number(age) ->
        record(state, "cadence.commanding.queue.oldest_eligible.age", age, attributes)

      nil ->
        :ok
    end

    Enum.reduce(sample.deadlines, state, fn entry, acc ->
      record_command_deadline(acc, entry, mission_id, now)
    end)
  end

  defp record_command_deadline(state, entry, mission_id, now) do
    command_id = entry.command_queue_entry_id

    if Map.has_key?(state.seen_command_deadlines, command_id) do
      state
    else
      case command_deadline_outcome(entry, now) do
        nil ->
          state

        outcome ->
          record(
            state,
            "cadence.commanding.deadline.result",
            1,
            %{"cadence.mission.id" => mission_id, "outcome" => outcome}
          )

          put_in(state.seen_command_deadlines[command_id], now)
      end
    end
  end

  defp sample_contact_realizations(state, mission_id, realizations, now) do
    Enum.reduce(realizations, state, fn realization, acc ->
      realized_contact_id = realization.realized_contact_id

      if Map.has_key?(acc.seen_realized_contacts, realized_contact_id) do
        acc
      else
        delay_seconds =
          max(
            DateTime.diff(realization.realized_at, realization.scheduled_starts_at, :millisecond),
            0
          ) /
            1_000

        record(
          acc,
          "cadence.contact.realization.delay",
          delay_seconds,
          %{"cadence.mission.id" => mission_id}
        )

        put_in(acc.seen_realized_contacts[realized_contact_id], now)
      end
    end)
  end

  defp newest_receipt_time(samples) do
    samples
    |> Enum.map(& &1.receipt_time)
    |> Enum.filter(&match?(%DateTime{}, &1))
    |> Enum.max(DateTime, fn -> nil end)
  end

  defp age_seconds(nil, _now), do: nil

  defp age_seconds(%DateTime{} = timestamp, %DateTime{} = now) do
    max(DateTime.diff(now, timestamp, :millisecond), 0) / 1_000
  end

  defp command_deadline_outcome(%{expires_at: nil}, _now), do: nil

  defp command_deadline_outcome(%{lifecycle_state: :released}, _now), do: "met"

  defp command_deadline_outcome(%{lifecycle_state: :pending, expires_at: expires_at}, now) do
    if DateTime.compare(expires_at, now) in [:lt, :eq], do: "missed"
  end

  defp command_deadline_outcome(_entry, _now), do: nil

  defp boolean_number(true), do: 1
  defp boolean_number(false), do: 0

  defp record(state, name, value, attributes) do
    Observability.record_metric(state.reporter, name, value, attributes)
  end

  defp prune_seen(state, now) do
    cutoff = window_start(now)

    %{
      state
      | seen_command_deadlines: prune_map(state.seen_command_deadlines, cutoff),
        seen_realized_contacts: prune_map(state.seen_realized_contacts, cutoff)
    }
  end

  defp prune_map(map, cutoff) do
    Map.filter(map, fn {_id, observed_at} ->
      DateTime.compare(observed_at, cutoff) in [:gt, :eq]
    end)
  end

  defp schedule_sample(interval_ms), do: Process.send_after(self(), :sample, interval_ms)

  defp active_mission_ids, do: Engine.running_mission_ids()

  defp contacts(mission_id, since), do: Schedule.health_sample(mission_id, since)

  defp window_start(now), do: DateTime.add(now, -@seen_retention_seconds, :second)

  defp latest_values(mission_id) do
    Query.latest_values_for_mission(mission_id)
  end

  defp command_sample(organization_id, mission_id, now, since) do
    Queue.health_sample(organization_id, mission_id, now, since)
  end
end
