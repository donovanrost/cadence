defmodule CadenceWeb.Scaling.ProfileScalingTest do
  @moduledoc """
  `GET /profiles/:profile_id` for a profile that every spacecraft of the mission uses, at 4 vs 40
  spacecraft (AU1). The profile's page lists its spacecraft by design only up to a page, so it is
  held to `:constant`.
  """
  use CadenceWeb.ScalingCase, async: false

  alias CadenceWeb.TestFixtures

  setup_all do
    %{fleet: Scaling.worlds(&world/1)}
  end

  defp world(n) do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    profile = TestFixtures.persist_spacecraft_profile!(mission)

    for i <- 1..n do
      TestFixtures.persist_spacecraft!(mission,
        display_name: "SC-#{i}",
        spacecraft_type_id: profile.spacecraft_type_id,
        spacecraft_type_version: profile.version
      )
    end

    %{
      conn: TestFixtures.member_conn(user),
      path: "/api/v1/missions/#{mission.mission_id}/profiles/#{profile.spacecraft_type_id}"
    }
  end

  test "GET /profiles/:profile_id scales with spacecraft", ctx do
    Scaling.assert_scales(
      ctx.fleet,
      [endpoint: "GET /profiles/:profile_id", quantity: :spacecraft],
      fn w ->
        conn = get(w.conn, w.path)
        assert conn.status == 200, "answered #{conn.status}"
        conn
      end
    )
  end
end
