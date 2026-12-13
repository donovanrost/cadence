defmodule Cadence.Management.Applications.Contracts.ConsoleContextTest do
  use ExUnit.Case, async: true

  alias Cadence.Management.Applications.Contracts.ConsoleContext

  test "constructs every tagged scope variant without unrelated identifiers" do
    assert %ConsoleContext{placement: :organization, organization_id: "org-1"} =
             organization = ConsoleContext.organization("org-1")

    assert %ConsoleContext{placement: :user, user_id: "user-1"} =
             user = ConsoleContext.user("user-1")

    assert %ConsoleContext{placement: :admin} = admin = ConsoleContext.admin()

    assert %ConsoleContext{placement: :mission, mission_id: "mission-1"} =
             mission = ConsoleContext.mission("mission-1")

    assert %ConsoleContext{placement: :spacecraft, mission_id: "mission-1", spacecraft_id: "sc-1"} =
             spacecraft = ConsoleContext.spacecraft("mission-1", "sc-1")

    assert Enum.all?([organization, user, admin, mission, spacecraft], &ConsoleContext.valid?/1)
  end

  test "rejects identifiers belonging to another scope" do
    refute ConsoleContext.valid?(%ConsoleContext{
             placement: :organization,
             mission_id: "mission-1"
           })

    refute ConsoleContext.valid?(%ConsoleContext{
             placement: :user,
             organization_id: "org-1",
             user_id: "user-1"
           })

    refute ConsoleContext.valid?(%ConsoleContext{placement: :admin, mission_id: "mission-1"})
    refute ConsoleContext.valid?(%ConsoleContext{placement: :mission, spacecraft_id: "sc-1"})
    refute ConsoleContext.valid?(%ConsoleContext{placement: :spacecraft, mission_id: "mission-1"})
  end
end
