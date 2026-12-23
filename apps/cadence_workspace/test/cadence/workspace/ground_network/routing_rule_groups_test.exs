defmodule Cadence.GroundNetwork.Comms.RoutingRuleGroupsTest do
  use ExUnit.Case, async: true

  alias Cadence.Workspace.OrganizationMissions

  test "a mission's worst state is the worst one with any spacecraft" do
    assert OrganizationMissions.worst(%{critical: 0, caution: 2, stale: 5, nominal: 9}) ==
             :caution

    assert OrganizationMissions.worst(%{never_heard: 3}) == :never_heard
    assert OrganizationMissions.worst(%{total: 0}) == nil
  end
end
