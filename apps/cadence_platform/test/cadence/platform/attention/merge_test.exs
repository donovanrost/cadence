defmodule Cadence.Platform.Attention.MergeTest do
  use ExUnit.Case, async: true

  alias Cadence.Platform.Attention.Contracts.Issue
  alias Cadence.Platform.Attention.Merge

  @now ~U[2026-12-15 12:00:00Z]

  defp issue(id, fields \\ []) do
    struct!(
      %Issue{
        source: "s",
        key: id,
        id: id,
        kind: :attention,
        priority: 2,
        state: :caution,
        cause_key: id
      },
      fields
    )
  end

  defp ids(issues), do: Enum.map(issues, & &1.id)

  test "sorts by priority, acknowledged last, due_at, since, lead, then id" do
    issues = [
      issue("p3", priority: 3),
      issue("acked", acknowledged?: true, due_at: DateTime.add(@now, 1)),
      issue("late", due_at: DateTime.add(@now, 600)),
      issue("soon", due_at: DateTime.add(@now, 60)),
      issue("p1", priority: 1),
      issue("undue-old", since: DateTime.add(@now, -600)),
      issue("undue-new", since: @now),
      issue("undue-none")
    ]

    assert ids(Merge.merge(issues)) ==
             ~w(p1 soon late undue-old undue-new undue-none acked p3)
  end

  test "a lead issue goes first on a full tie; the id is the last tie-break" do
    issues = [issue("b"), issue("a"), issue("z", lead?: true)]
    assert ids(Merge.merge(issues)) == ~w(z a b)
  end

  test "an issue hides the issues whose cause key it supersedes" do
    issues = [
      issue("runtime", cause_key: "mission_runtime", priority: 1),
      issue("apply", supersedes: ["mission_runtime"]),
      issue("other")
    ]

    assert ids(Merge.merge(issues)) == ~w(apply other)
    assert ids(Merge.merge(Enum.take(issues, 1))) == ~w(runtime)
  end

  test "counts by priority, and the distinct craft of the P1 issues" do
    issues = [
      issue("a", priority: 1, spacecraft_ids: ["sc-1", "sc-2"]),
      issue("b", priority: 1, spacecraft_ids: ["sc-2"]),
      issue("c", spacecraft_ids: ["sc-9"]),
      issue("d", priority: 3)
    ]

    assert Merge.counts(issues) == %{p1: 2, p2: 1, p3: 1, spacecraft_p1: 2}

    # Only the craft the consumer could name count.
    assert Merge.counts(issues, MapSet.new(["sc-2"])).spacecraft_p1 == 1
  end
end
