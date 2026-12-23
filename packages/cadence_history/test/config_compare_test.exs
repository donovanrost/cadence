defmodule Cadence.History.ConfigCompareTest do
  @moduledoc """
  The aged build's REST smoke compares the revision the aged data starts at with the one before it
  (`from = first_revision - 1`, `to = first_revision`; BUG-MS3-5). That range must show a net change at
  every build length, while revisions 5-6 at 15 days are the first apply-and-revert pair and net to zero.
  Pure, so `async: true`.
  """
  use ExUnit.Case, async: true

  alias Cadence.History.{ConfigRows, Context, Profile}

  @root Path.expand("../../..", __DIR__)

  defp world(days) do
    profile = Profile.with_days(Profile.load!(Path.join(@root, "dev/aged/profile.json")), days)
    ctx = Context.fixture(500, ~N[2026-11-18 00:00:00], ~N[2026-12-18 20:00:00])
    {profile, ctx, ConfigRows.schedule(profile, ctx)}
  end

  for days <- [7, 15, 30] do
    test "the smoke's compare range has a net change at #{days} days" do
      {profile, ctx, schedule} = world(unquote(days))
      first = Profile.get(profile, ["configuration", "first_revision"])

      assert ConfigRows.net_change(schedule, profile, ctx, first - 1, first) != []
    end
  end

  test "revisions 5 to 6 net to zero at 15 days (the range the smoke used to compare)" do
    {profile, ctx, schedule} = world(15)

    assert Enum.map(Enum.take(schedule, 2), & &1.revision) == [5, 6]
    assert ConfigRows.net_change(schedule, profile, ctx, 4, 6) == []
  end
end
