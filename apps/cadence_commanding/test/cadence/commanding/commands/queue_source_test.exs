defmodule Cadence.Commanding.Commands.QueueSourceTest do
  use ExUnit.Case, async: true

  alias Cadence.Attention.Issues.Merge
  alias Cadence.Commanding.Commands.QueueSource

  @now ~U[2026-11-08 02:41:17Z]

  defp command_row(id, status, opts \\ []) do
    %{
      command_request_id: id,
      command_id: Keyword.get(opts, :command_id, "PWR_MODE"),
      command_name: "Set power mode",
      target: "ep-1",
      target_name: "EARENDIL-001",
      requested_by: "Mira K.",
      requested_at: Keyword.get(opts, :requested_at, ago(600)),
      status: status,
      occurred_at: Keyword.get(opts, :occurred_at, ago(300))
    }
  end

  defp ago(seconds), do: DateTime.add(@now, -seconds)

  defp failed(rows),
    do: rows |> QueueSource.failed(@now, 86_400, %{"ep-1" => "sc1"}) |> Merge.merge()

  test "failed and indeterminate commands in the lookback are P1, grouped by command" do
    issues =
      failed([
        command_row("r1", :failed, occurred_at: ago(60)),
        command_row("r2", :failed, occurred_at: ago(120)),
        command_row("r3", :indeterminate),
        command_row("r4", :failed, occurred_at: ago(90_000)),
        command_row("r5", :released)
      ])

    # Oldest first within P1: the indeterminate request (5 min ago) predates both failures.
    assert Enum.map(issues, & &1.id) == [
             "command_failed:indeterminate:PWR_MODE",
             "command_failed:failed:PWR_MODE"
           ]

    [_uncertain, failed] = issues
    assert failed.fields.outcome == :failed
    assert failed.since == ago(120)
    assert Enum.map(failed.fields.command_requests, & &1.id) == ["r2", "r1"]
    assert failed.fields.command == %{id: "PWR_MODE", name: "Set power mode"}
    assert failed.spacecraft_ids == ["sc1"]
    assert hd(failed.fields.command_requests).spacecraft_id == "sc1"
    assert Merge.counts(issues).spacecraft_p1 == 1
  end

  test "a command group awaiting the viewer is one decision, however many members it has" do
    groups = [
      %{
        id: "g1",
        title: "Load shed",
        member_count: 40,
        target_count: 40,
        requested_by: %{"user_id" => "other"},
        requested_at: ago(900)
      }
    ]

    assert [%{id: "approval:viewer", count: 1, since: since} = issue] =
             QueueSource.approval(groups)

    assert since == ago(900)
    assert issue.spacecraft_ids == []
    assert [%{id: "g1", member_count: 40}] = issue.fields.command_groups
  end

  test "no group awaiting the viewer is no decision, and a queued request no failure" do
    assert QueueSource.approval([]) == []
    assert failed([command_row("queued", :queued)]) == []
  end
end
