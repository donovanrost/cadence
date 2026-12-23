defmodule Cadence.Workspace.MissionHealthSamplerTest do
  use Cadence.UnitCase, async: false

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Workspace.MissionHealthSampler

  test "classifies recent telemetry as available during an expected live downlink" do
    now = ~U[2026-07-18 04:00:00Z]

    sample = %{
      pending: 1,
      oldest_eligible_enqueued_at: DateTime.add(now, -10, :second),
      deadlines: [
        deadline("command-met", :released, DateTime.add(now, 60, :second)),
        deadline("command-missed", :pending, DateTime.add(now, -1, :second))
      ]
    }

    start_sampler(
      now,
      contacts(1, [realization(now)]),
      [%Sample{receipt_time: DateTime.add(now, -5, :second)}],
      sample
    )

    assert_receive {:otel_metric_record, "cadence.commanding.queue.pending", 1,
                    %{"cadence.mission.id" => "mission-test"}, _observed_at}

    assert_receive {:otel_metric_record, "cadence.commanding.queue.oldest_eligible.age", 10.0,
                    %{"cadence.mission.id" => "mission-test"}, _observed_at}

    assert_receive {:otel_metric_record, "cadence.telemetry.expected", 1,
                    %{"cadence.mission.id" => "mission-test"}, _observed_at}

    assert_receive {:otel_metric_record, "cadence.telemetry.availability.interval", 1,
                    %{"cadence.mission.id" => "mission-test", "outcome" => "met"}, _observed_at}

    assert_receive {:otel_metric_record, "cadence.commanding.deadline.result", 1,
                    %{"cadence.mission.id" => "mission-test", "outcome" => "met"}, _observed_at}

    assert_receive {:otel_metric_record, "cadence.commanding.deadline.result", 1,
                    %{"cadence.mission.id" => "mission-test", "outcome" => "missed"},
                    _observed_at}

    assert_receive {:otel_metric_record, "cadence.contact.realization.delay", 3.0,
                    %{"cadence.mission.id" => "mission-test"}, _observed_at}
  end

  test "does not classify silence as unavailable outside an expected contact" do
    now = ~U[2026-07-18 04:00:00Z]

    start_sampler(now, contacts(0, [realization(now)]), [], empty_commands())

    assert_receive {:otel_metric_record, "cadence.telemetry.expected", 0,
                    %{"cadence.mission.id" => "mission-test"}, _observed_at}

    refute_receive {:otel_metric_record, "cadence.telemetry.availability.interval", _value,
                    _attributes, _observed_at},
                   50
  end

  test "classifies missing telemetry as unavailable during expected downlink" do
    now = ~U[2026-07-18 04:00:00Z]

    start_sampler(now, contacts(1, [realization(now)]), [], empty_commands())

    assert_receive {:otel_metric_record, "cadence.telemetry.availability.interval", 1,
                    %{"cadence.mission.id" => "mission-test", "outcome" => "missed"},
                    _observed_at}
  end

  # QA-602: the organization is the mission's, not a contact's.
  test "samples the command queue of a mission that has no contact" do
    now = ~U[2026-07-18 04:00:00Z]

    sample = %{empty_commands() | pending: 4}

    start_sampler(now, contacts(0, []), [], sample)

    assert_receive {:otel_metric_record, "cadence.commanding.queue.pending", 4,
                    %{"cadence.mission.id" => "mission-test"}, _observed_at}
  end

  defp start_sampler(now, contacts, samples, command_sample) do
    start_supervised!(
      {MissionHealthSampler,
       reporter: self(),
       interval_ms: 60_000,
       freshness_grace_seconds: 30,
       mission_ids_fun: fn -> ["mission-test"] end,
       organization_id_fun: fn "mission-test" -> "org-test" end,
       contacts_fun: fn "mission-test", %DateTime{} -> contacts end,
       latest_values_fun: fn "mission-test" -> samples end,
       command_sample_fun: fn "org-test", "mission-test", ^now, %DateTime{} -> command_sample end,
       now_fun: fn -> now end}
    )
  end

  defp contacts(expected, realizations) do
    %{
      expected_live_downlink: expected,
      realizations: realizations
    }
  end

  defp realization(now) do
    %{
      realized_contact_id: "realized-test",
      realized_at: now,
      scheduled_starts_at: DateTime.add(now, -3, :second)
    }
  end

  defp empty_commands,
    do: %{pending: 0, oldest_eligible_enqueued_at: nil, deadlines: []}

  defp deadline(id, lifecycle_state, expires_at) do
    %{command_queue_entry_id: id, lifecycle_state: lifecycle_state, expires_at: expires_at}
  end
end
