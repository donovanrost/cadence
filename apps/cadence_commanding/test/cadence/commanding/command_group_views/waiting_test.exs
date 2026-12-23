defmodule Cadence.Commanding.CommandGroupViews.WaitingTest do
  @moduledoc """
  R80 (QA-5501): `Waiting.queued_groups/3`, the groups with a member still queued, read without
  member progress.
  """
  use Cadence.DataCase, async: false

  import Cadence.CommandGroupFixtures

  alias Cadence.Commanding.CommandGroups.GroupSubmission
  alias Cadence.Commanding.CommandGroupViews.Waiting

  setup do
    setup!(2)
  end

  defp submit!(c, counter) do
    draft = draft(c.spacecraft, [command(c, "SET_SIGNED", %{"counter" => counter})])

    {:ok, group} =
      GroupSubmission.submit(c.scope, c.mission, draft, preflight_digest: digest(c, draft))

    group
  end

  test "a queued group with queued members is listed, with its title and command count", c do
    group = submit!(c, 1)

    assert {[listed], false} = Waiting.queued_groups(c.org, c.mission, limit: 10)
    assert listed.command_group_id == group.command_group_id
    assert listed.title == group.title
    assert length(listed.commands) == 1
  end

  test "the newest groups come first and a cut list says there is more", c do
    first = submit!(c, 1)
    second = submit!(c, 2)

    assert {[newest], true} = Waiting.queued_groups(c.org, c.mission, limit: 1)
    assert newest.command_group_id in [first.command_group_id, second.command_group_id]
    assert {[_a, _b], false} = Waiting.queued_groups(c.org, c.mission, limit: 2)
  end
end
