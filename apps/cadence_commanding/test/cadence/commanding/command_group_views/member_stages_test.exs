defmodule Cadence.Commanding.CommandGroupViews.MemberStagesTest do
  @moduledoc """
  The SQL stages (`MemberStages`) against the per-member projection (`Members`, which reads each
  member through `Commands.snapshot/3`): for a spread of state mixes of the request, its queue
  entry, its release attempt and its verifiers, the SQL target stage, the progress counts, the
  `finished` flag and the expiry counts are the projection's.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Commanding.CommandGroupViews.{Members, MemberStages}
  alias Cadence.GroupStageFixtures, as: Stages

  @sent ~w(radiating executed indeterminate verified no_verifier verify_failed)a

  @lifecycles [:approval_pending, :queued, :released, :canceled, :rejected]
  @verifications [nil, :pending, :satisfied, :failed, :not_required]
  @entries [nil, :pending, :release_pending, :released]

  @attempts [
    nil,
    {:release_pending, nil},
    {:released, :pending},
    {:released, :satisfied},
    {:released, :not_required},
    {:released, :failed},
    {:release_failed, nil},
    {:release_uncertain, nil},
    {:canceled, nil}
  ]

  @verifier_sets [[], [:satisfied], [:pending], [:failed], [:timed_out], [:satisfied, :pending]]

  setup do
    Stages.scope!()
  end

  # A spread of every dimension, fixed by the seed: the whole product is 5,400 states.
  defp mixes(count) do
    :rand.seed(:exsss, {7, 11, 13})

    for(
      lifecycle <- @lifecycles,
      verification <- @verifications,
      entry <- @entries,
      attempt <- @attempts,
      verifiers <- @verifier_sets,
      attempt != nil or verifiers == [],
      do: %{
        lifecycle: lifecycle,
        verification: verification,
        entry: entry,
        attempt: attempt,
        verifiers: verifiers
      }
    )
    |> Enum.shuffle()
    |> Enum.take(count)
    |> Enum.with_index()
    |> Enum.map(fn {mix, i} ->
      if mix.lifecycle == :canceled and rem(i, 3) == 0,
        do: Map.put(mix, :cancellation, "expired"),
        else: mix
    end)
  end

  # What the projection says, per target: the whole group read member by member.
  defp projected(c, group) do
    rows = Enum.map(0..(length(group.targets) - 1)//1, &%{index: &1, blocked_by: nil})
    Members.targets(c.org, c.mission, group, rows)
  end

  defp sql_targets(c, group, filter \\ %{}) do
    filter =
      Map.merge(
        %{stages: nil, q: nil, needs_you: false, unnamed: false, after_index: nil, limit: 500},
        filter
      )

    MemberStages.targets(c.org, c.mission, group, filter)
  end

  defp assert_agrees(c, group) do
    projection = projected(c, group)
    sql = sql_targets(c, group)

    assert sql.total == length(projection)

    for {%{index: index, stage: expected}, %{index: index, stage: actual}} <-
          Enum.zip(projection, sql.rows) do
      assert actual == expected, "target #{index}: SQL #{actual}, projection #{expected}"
    end

    members = Enum.flat_map(projection, & &1.members)

    expected_progress = projection |> Enum.frequencies_by(& &1.stage)

    stats =
      c.org |> MemberStages.progress(c.mission, [group]) |> Map.fetch!(group.command_group_id)

    assert stats.progress == expected_progress
    assert stats.finished == Enum.all?(projection, &(&1.stage in MemberStages.finished()))
    assert stats.expired == Enum.count(members, &(&1.end_reason == :expired))
    assert stats.sent == Enum.count(members, &(&1.stage in @sent))
    projection
  end

  test "one member per target, across every state mix", c do
    mixes = mixes(450)
    group = Stages.group!(c, length(mixes))

    mixes
    |> Enum.with_index()
    |> Enum.each(fn {mix, i} -> Stages.member!(c, group, i, 0, mix) end)

    projection = assert_agrees(c, group)

    # The spread reaches every member stage the screens name, so the equality means something.
    stages = projection |> Enum.map(& &1.stage) |> Enum.uniq() |> Enum.sort()

    for stage <-
          ~w(awaiting_go queued_for_contact radiating executed verified no_verifier verify_failed
             release_failed indeterminate canceled rejected)a do
      assert stage in stages, "no target reached #{stage}"
    end
  end

  # R55: the open requests alone decide which groups are unfinished. A queued group's members
  # have all left `approval_pending`, so the mixes here leave that state out.
  test "the unfinished groups are those whose progress is not finished, from the open requests",
       c do
    groups =
      mixes(900)
      |> Enum.reject(&(&1.lifecycle == :approval_pending))
      |> Enum.chunk_every(4)
      |> Enum.map(fn chunk ->
        group = Stages.group!(c, length(chunk))

        chunk
        |> Enum.with_index()
        |> Enum.each(fn {mix, target} -> Stages.member!(c, group, target, 0, mix) end)

        group
      end)

    projected =
      for group <- groups,
          not MemberStages.progress(c.org, c.mission, [group])[group.command_group_id].finished,
          do: group.command_group_id

    unfinished = MemberStages.unfinished_groups(c.org, c.mission)
    assert Enum.sort(unfinished) == Enum.sort(projected)
    # Both kinds of group are there, so the equality says something.
    assert projected != [] and length(projected) < length(groups)
  end

  test "a target's stage is its first unfinished member's, else its last member's", c do
    mixes = mixes(450)
    group = Stages.group!(c, 150)

    mixes
    |> Enum.chunk_every(3)
    |> Enum.with_index()
    |> Enum.each(fn {chunk, target} ->
      chunk
      |> Enum.with_index()
      |> Enum.each(fn {mix, position} -> Stages.member!(c, group, target, position, mix) end)
    end)

    assert_agrees(c, group)
  end

  test "a target with no members is excluded, and a rejected member of an excluded target too",
       c do
    group =
      Stages.group!(c, 4, decision: %{"kind" => "go_excluding", "excluded" => ["sc-1"]})

    Stages.member!(c, group, 0, 0, %{lifecycle: :rejected})
    Stages.member!(c, group, 1, 0, %{lifecycle: :rejected})
    Stages.member!(c, group, 2, 0, %{lifecycle: :queued})

    projection = assert_agrees(c, group)

    assert Enum.map(projection, & &1.stage) == [
             :rejected,
             :excluded,
             :queued_for_contact,
             :excluded
           ]
  end

  test "progress of several groups is one statement and each group's own", c do
    a = Stages.group!(c, 2)
    b = Stages.group!(c, 2)
    Stages.member!(c, a, 0, 0, %{attempt: {:released, :satisfied}, entry: :released})
    Stages.member!(c, a, 1, 0, %{})
    Stages.member!(c, b, 0, 0, %{attempt: {:release_uncertain, nil}})

    stats = MemberStages.progress(c.org, c.mission, [a, b, a])

    assert stats[a.command_group_id].progress == %{verified: 1, queued_for_contact: 1}
    assert stats[a.command_group_id].finished == false
    assert stats[b.command_group_id].progress == %{indeterminate: 1, excluded: 1}
    assert stats[b.command_group_id].finished == false
  end

  test "targets page by stage, name and cursor in SQL", c do
    group = Stages.group!(c, 9)

    for i <- 0..8 do
      spec = if rem(i, 3) == 0, do: %{lifecycle: :canceled}, else: %{}
      Stages.member!(c, group, i, 0, spec)
    end

    all = sql_targets(c, group, %{limit: 4})
    assert Enum.map(all.rows, & &1.index) == [0, 1, 2, 3]
    assert all.total == 9 and all.more?

    rest = sql_targets(c, group, %{limit: 4, after_index: 3})
    assert Enum.map(rest.rows, & &1.index) == [4, 5, 6, 7]
    assert rest.total == 9 and rest.more?

    last = sql_targets(c, group, %{limit: 4, after_index: 7})
    assert Enum.map(last.rows, & &1.index) == [8]
    refute last.more?

    past = sql_targets(c, group, %{limit: 4, after_index: 8})
    assert past.rows == [] and past.total == 9

    canceled = sql_targets(c, group, %{stages: ["canceled"]})
    assert Enum.map(canceled.rows, & &1.index) == [0, 3, 6]
    assert canceled.total == 3

    named = sql_targets(c, group, %{q: "sat 7"})
    assert Enum.map(named.rows, & &1.index) == [7]
    assert sql_targets(c, group, %{q: "sc-4"}).total == 1
  end

  test "a waiting target is blocked by the uncertain release holding its lane", c do
    group = Stages.group!(c, 3)
    Stages.member!(c, group, 0, 0, %{lane: "lane-held"})
    Stages.member!(c, group, 1, 0, %{lane: "lane-free"})
    ahead = Stages.group!(c, 1)

    holder =
      Stages.member!(c, ahead, 0, 0, %{lane: "lane-held", attempt: {:release_uncertain, nil}})

    page = sql_targets(c, group)

    assert [%{index: 0, blocked_by: blocked}, %{index: 1, blocked_by: nil}, %{blocked_by: nil}] =
             page.rows

    assert blocked == holder.command_request_id

    needs = sql_targets(c, group, %{needs_you: true})
    assert Enum.map(needs.rows, & &1.index) == [0]
    assert needs.total == 1
  end

  test "the members still waiting for their contact, by target", c do
    group = Stages.group!(c, 3)
    waiting = Stages.member!(c, group, 0, 0, %{})
    Stages.member!(c, group, 1, 0, %{attempt: {:released, :satisfied}, entry: :released})
    other = Stages.member!(c, group, 2, 0, %{})

    assert [{0, id0}, {2, id2}] =
             c.org |> MemberStages.waiting(c.mission, group, [0, 1, 2]) |> Enum.sort()

    assert {id0, id2} == {waiting.command_request_id, other.command_request_id}
    assert [{2, ^id2}] = MemberStages.waiting(c.org, c.mission, group, [2])
  end

  test "the digest moves with a member's state and not otherwise", c do
    group = Stages.group!(c, 2)
    Stages.member!(c, group, 0, 0, %{})
    same = MemberStages.digest(c.org, c.mission, group)
    assert MemberStages.digest(c.org, c.mission, group) == same

    Stages.member!(c, group, 1, 0, %{attempt: {:released, :satisfied}, entry: :released})
    refute MemberStages.digest(c.org, c.mission, group) == same
  end
end
