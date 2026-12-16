defmodule Cadence.Workspace.FleetStatus.QueueSourceTest do
  use ExUnit.Case, async: true

  alias Cadence.Attention.Issues.Merge
  alias Cadence.Workspace.FleetStatus.QueueSource

  @now ~U[2026-11-08 02:41:17Z]

  defp craft(id, state, opts \\ []) do
    %{
      id: id,
      state: state,
      plane: Keyword.get(opts, :plane),
      last_received_at: Keyword.get(opts, :last_received_at, ago(60))
    }
  end

  defp ago(seconds), do: DateTime.add(@now, -seconds)

  test "stale spacecraft group by plane (P2); never heard ones are one P3 issue" do
    issues =
      [
        craft("s1", :stale, plane: 2, last_received_at: ago(4_000)),
        craft("s2", :stale, plane: 2, last_received_at: ago(2_000)),
        craft("s3", :stale),
        craft("n1", :never_heard, last_received_at: nil),
        craft("ok", :nominal)
      ]
      |> QueueSource.build()
      |> Merge.merge()

    assert Enum.map(issues, & &1.id) == ["stale:plane:2", "stale:plane:none", "never_heard"]

    [plane2, none, never] = issues
    assert %{priority: 2, state: :stale, count: 2, since: since} = plane2
    assert since == ago(4_000)
    assert plane2.fields.plane == 2
    assert plane2.spacecraft_ids == ["s1", "s2"]
    assert none.spacecraft_ids == ["s3"]
    assert %{priority: 3, state: :off, count: 1, spacecraft_ids: ["n1"]} = never
  end

  test "a fleet that is all fresh raises nothing" do
    assert QueueSource.build([craft("a", :nominal)]) == []
  end
end
