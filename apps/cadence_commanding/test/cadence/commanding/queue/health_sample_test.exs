defmodule Cadence.Commanding.Queue.HealthSampleTest do
  @moduledoc """
  R60 (QA-CPA01): `Queue.health_sample/4` equals what the mission health sampler computed from
  the mission's whole queue (pending count, oldest eligible enqueue time, deadline entries) on a
  mixed fixture. (That its cost does not grow with the history is
  `MissionHealthSamplerScalingTest`'s.)
  """
  use Cadence.DataCase, async: false

  alias Cadence.Commanding.Queue
  alias Cadence.Commanding.Queue.CommandQueueEntryRow
  alias Cadence.Commanding.Queue.Contracts.CommandQueueEntry
  alias Cadence.CommandReviewFixtures, as: Fixtures
  alias Cadence.Platform.Repo

  @now ~U[2026-12-01 12:00:00.000000Z]

  setup do
    {:ok, c: Fixtures.scope!()}
  end

  defp entry!(c, state, opts) do
    request = Fixtures.request!(c, %{lifecycle_state: :queued, requested_at: @now})

    %{
      command_request_id: request.command_request_id,
      organization_id: c.org,
      mission_id: c.mission,
      source_endpoint_ref: request.source_endpoint_ref,
      queue_lane_key: request.source_endpoint_ref,
      queue_sequence: System.unique_integer([:positive]),
      lifecycle_state: state,
      enqueued_at: Keyword.fetch!(opts, :enqueued_at),
      not_before: opts[:not_before],
      expires_at: opts[:expires_at]
    }
    |> CommandQueueEntry.new()
    |> CommandQueueEntryRow.changeset()
    |> Repo.insert!()
  end

  # The computation the sampler had: every entry of the mission, filtered in Elixir.
  defp whole_history(c, since) do
    entries = Queue.list_command_queue_entries(c.org, c.mission)
    pending = Enum.filter(entries, &(&1.lifecycle_state == :pending))

    eligible =
      Enum.filter(
        pending,
        &(is_nil(&1.not_before) or DateTime.compare(&1.not_before, @now) != :gt)
      )

    %{
      pending: length(pending),
      oldest_eligible_enqueued_at:
        eligible |> Enum.map(& &1.enqueued_at) |> Enum.min(DateTime, fn -> nil end),
      deadlines:
        for entry <- entries,
            entry.expires_at != nil,
            deadline?(entry, since) do
          %{
            command_queue_entry_id: entry.command_queue_entry_id,
            lifecycle_state: entry.lifecycle_state,
            expires_at: entry.expires_at
          }
        end
    }
  end

  # The entries `command_deadline_outcome/2` classified: released ones (those enqueued within
  # the window are what the bounded read keeps) and pending ones that have expired.
  defp deadline?(%{lifecycle_state: :released, enqueued_at: at}, since),
    do: DateTime.compare(at, since) != :lt

  defp deadline?(%{lifecycle_state: :pending, expires_at: at}, _since),
    do: DateTime.compare(at, @now) != :gt

  defp deadline?(_entry, _since), do: false

  test "equals the whole-history computation on a mixed fixture", %{c: c} do
    since = DateTime.add(@now, -86_400)
    hours = &DateTime.add(@now, -&1 * 3_600)

    entry!(c, :pending, enqueued_at: hours.(5))
    entry!(c, :pending, enqueued_at: hours.(3), not_before: DateTime.add(@now, 600))
    entry!(c, :pending, enqueued_at: hours.(2), not_before: hours.(1))
    entry!(c, :pending, enqueued_at: hours.(1), expires_at: DateTime.add(@now, -1))
    entry!(c, :pending, enqueued_at: hours.(1), expires_at: DateTime.add(@now, 60))
    entry!(c, :released, enqueued_at: hours.(2), expires_at: DateTime.add(@now, 60))
    entry!(c, :released, enqueued_at: hours.(2))
    entry!(c, :released, enqueued_at: hours.(72), expires_at: hours.(70))
    entry!(c, :canceled, enqueued_at: hours.(2), expires_at: hours.(1))
    entry!(c, :release_pending, enqueued_at: hours.(2), expires_at: hours.(1))

    expected = whole_history(c, since)
    sample = Queue.health_sample(c.org, c.mission, @now, since)

    assert expected.pending == 5
    assert length(expected.deadlines) == 2
    assert sample.pending == expected.pending
    assert sample.oldest_eligible_enqueued_at == hours.(5)
    assert sample.oldest_eligible_enqueued_at == expected.oldest_eligible_enqueued_at

    assert Enum.sort_by(sample.deadlines, & &1.command_queue_entry_id) ==
             Enum.sort_by(expected.deadlines, & &1.command_queue_entry_id)
  end

  test "an empty queue has nothing pending and no deadline", %{c: c} do
    assert %{pending: 0, oldest_eligible_enqueued_at: nil, deadlines: []} =
             Queue.health_sample(c.org, c.mission, @now, DateTime.add(@now, -86_400))
  end
end
