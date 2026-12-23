defmodule CadenceWeb.Console.Workspace.AuditReadYourWritesTest do
  @moduledoc """
  R108d (DEC-R88-2): an audited write is in the audit log a second later. The real Trigger and
  Refresher run (this test alone leaves the manual refresh mode), and the entries are fresh, so the
  GET itself never asks for a build: the entry is there only because the write told the audit.
  The test waits for the `audit_built` hint (the same one the console listens on), bounded at 1 s.
  """
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Platform.ScopedReadUpdates
  alias CadenceWeb.TestFixtures

  @bound_ms 1_000

  setup do
    org = TestFixtures.persist_org!()
    admin = TestFixtures.persist_user!(display_name: "Ada")
    TestFixtures.grant_membership!(admin, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)

    previous = Application.get_all_env(:cadence_workspace)
    Application.put_env(:cadence_workspace, :organization_audit_refresh, :background)
    Application.put_env(:cadence_workspace, :organization_audit_ttl_ms, 60_000)

    on_exit(fn ->
      for key <- [:organization_audit_refresh, :organization_audit_ttl_ms],
          do: Application.put_env(:cadence_workspace, key, previous[key])
    end)

    base = "/api/v1/organizations/#{org.organization_id}"
    TestFixtures.build_audit_at!(base)
    :ok = ScopedReadUpdates.subscribe(:audit_built, org.organization_id, nil)

    %{admin: admin, org: org, mission: mission, base: base}
  end

  defp actions(c) do
    c.admin
    |> TestFixtures.member_conn()
    |> get(c.base <> "/audit")
    |> json_response(200)
    |> get_in(["data", "events"])
    |> Enum.map(& &1["action"])
  end

  test "an invitation is in the audit within a second of the write", c do
    refute "Invited ana@example.com as member" in actions(c)

    c.admin
    |> TestFixtures.member_conn()
    |> post(c.base <> "/invitations", %{"email" => "ana@example.com"})
    |> json_response(201)

    org = c.org.organization_id
    assert_receive {:audit_built, ^org, _mission}, @bound_ms
    assert "Invited ana@example.com as member" in actions(c)
  end

  test "a settings change is in the audit within a second of the write", c do
    c.admin
    |> TestFixtures.member_conn()
    |> put(
      "/api/v1/missions/#{c.mission.mission_id}/settings/cadence.configuration",
      %{"values" => %{"profile_framing_generations" => false}}
    )
    |> json_response(201)

    org = c.org.organization_id
    assert_receive {:audit_built, ^org, _mission}, @bound_ms
    assert "Changed Configuration settings" in actions(c)
  end
end
