defmodule Cadence.Fleet.SpacecraftNeighboursTest do
  @moduledoc "R50a: the previous and next spacecraft of one, in one statement."
  use Cadence.DataCase, async: true

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Missions.Contracts.Mission
  alias Cadence.Platform.Organizations
  alias Cadence.Platform.Organizations.Contracts.Organization

  setup do
    {:ok, org} =
      Organizations.persist_organization(
        Organization.new(%{
          display_name: "Acme",
          slug: "acme-#{System.unique_integer([:positive])}"
        })
      )

    {:ok, mission} =
      Missions.persist_mission(
        Mission.new(%{
          organization_id: org.organization_id,
          slug: "m-#{System.unique_integer([:positive])}",
          display_name: "Mission One"
        })
      )

    %{org: org.organization_id, mission: mission.mission_id}
  end

  defp add(c, name, scid, metadata) do
    {:ok, craft} =
      SpacecraftStore.persist_spacecraft(
        c.org,
        Spacecraft.new(%{
          mission_id: c.mission,
          display_name: name,
          scid: scid,
          metadata: metadata
        })
      )

    craft
  end

  test "a spacecraft in a plane has its plane's neighbours by slot, then SCID", c do
    a = add(c, "A", 10, %{"plane" => 1, "slot" => 3})
    b = add(c, "B", 11, %{"plane" => "1", "slot" => 1})
    d = add(c, "D", 12, %{"plane" => 1, "slot" => 2})
    # Another plane, and a spacecraft with no plane: neither is a neighbour.
    add(c, "E", 13, %{"plane" => 2, "slot" => 2})
    add(c, "F", 14, %{})

    assert {:ok, %{prev: nil, next: %{id: next_of_b, scid: 12, name: "D"}}} =
             Spacecraft.neighbours(c.org, c.mission, b.spacecraft_id)

    assert next_of_b == d.spacecraft_id

    assert {:ok, %{prev: %{scid: 11}, next: %{scid: 10}}} =
             Spacecraft.neighbours(c.org, c.mission, d.spacecraft_id)

    assert {:ok, %{prev: %{scid: 12}, next: nil}} =
             Spacecraft.neighbours(c.org, c.mission, a.spacecraft_id)
  end

  test "a slot that is missing sorts by SCID among the plane", c do
    add(c, "A", 5, %{"plane" => 1, "slot" => 9})
    no_slot = add(c, "B", 7, %{"plane" => 1})
    add(c, "C", 20, %{"plane" => 1, "slot" => 8})

    # B's key is its SCID, 7: before slot 8 (C) and 9 (A).
    assert {:ok, %{prev: nil, next: %{scid: 20}}} =
             Spacecraft.neighbours(c.org, c.mission, no_slot.spacecraft_id)
  end

  test "a spacecraft with no plane has the fleet's neighbours by SCID", c do
    add(c, "A", 1, %{"plane" => 4, "slot" => 1})
    free = add(c, "B", 5, %{})
    add(c, "C", 9, %{"plane" => 2, "slot" => 1})

    assert {:ok, %{prev: %{scid: 1}, next: %{scid: 9}}} =
             Spacecraft.neighbours(c.org, c.mission, free.spacecraft_id)
  end

  test "archived and other missions' spacecraft are not neighbours or subjects", c do
    {:ok, other} =
      Missions.persist_mission(
        Mission.new(%{
          organization_id: c.org,
          slug: "o-#{System.unique_integer([:positive])}",
          display_name: "Other"
        })
      )

    a = add(c, "A", 1, %{})
    gone = add(c, "B", 2, %{})
    add(c, "C", 3, %{})

    {:ok, _archived} =
      SpacecraftStore.archive_spacecraft(c.org, c.mission, gone.spacecraft_id, %{})

    outsider =
      add(%{org: c.org, mission: other.mission_id}, "Z", 2, %{})

    assert {:ok, %{prev: nil, next: %{scid: 3}}} =
             Spacecraft.neighbours(c.org, c.mission, a.spacecraft_id)

    assert {:error, :spacecraft_not_found} =
             Spacecraft.neighbours(c.org, c.mission, gone.spacecraft_id)

    assert {:error, :spacecraft_not_found} =
             Spacecraft.neighbours(c.org, c.mission, outsider.spacecraft_id)
  end
end
