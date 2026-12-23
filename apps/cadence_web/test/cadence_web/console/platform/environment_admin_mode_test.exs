defmodule CadenceWeb.Console.Platform.EnvironmentAdminModeTest do
  @moduledoc """
  #1290: platform authority exists only in admin mode, which is entered explicitly, expires and
  is audited. The environment admin signs in like anyone else, to a session without admin mode,
  and enters it through the same step-up as every platform admin, with its environment password.
  """
  # Sync: one test shortens the global admin-mode TTL.
  use CadenceWeb.ConnCase, async: false

  @moduletag :capture_log

  alias Cadence.Platform.Accounts.{AttemptLimit, EnvironmentAdminPolicy}
  alias Cadence.Platform.Auth
  alias Cadence.Platform.PlatformAudit
  alias Cadence.Platform.Repo

  @email "environment-admin-1290@example.com"
  @password "environment-admin-password-1290"
  @user_id "user_environment_admin"

  setup do
    AttemptLimit.reset()
    on_exit(&AttemptLimit.reset/0)

    {:ok, _admin} =
      Auth.reconcile_environment_admin(
        EnvironmentAdminPolicy.from_config(
          enabled: true,
          email: @email,
          display_name: "Environment Admin",
          password: @password
        )
      )

    :ok
  end

  defp sign_in do
    conn =
      post(build_conn(), "/api/v1/auth/sign-in", %{"email" => @email, "password" => @password})

    assert json_response(conn, 200)
    conn
  end

  defp session(conn), do: conn |> recycle() |> get("/api/v1/session") |> json_response(200)

  defp step_up(conn, password \\ @password),
    do: conn |> recycle() |> post("/api/v1/session/admin-mode", %{"password" => password})

  defp entered_events,
    do: Enum.filter(PlatformAudit.list_events(), &(&1.action == "admin_mode_entered"))

  test "signing in as the environment admin leaves admin mode off and writes no admin_mode_entered" do
    conn = sign_in()

    assert get_session(conn, :admin_mode_expires_at) == nil

    data = session(conn)["data"]
    assert data["user"]["id"] == @user_id
    assert data["admin_mode"] == false
    assert data["admin_mode_expires_at"] == nil
    assert data["platform_admin_eligible"] == true
    refute "platform_admin" in data["capabilities"]
    assert data["organizations"] == []

    assert %{"error" => %{"code" => "admin_mode_required"}} =
             conn |> recycle() |> get("/api/v1/admin/organizations") |> json_response(403)

    assert entered_events() == []
  end

  test "the step-up grants no admin mode when its audit entry can't be written (#1297)" do
    conn = sign_in()

    Repo.query!("""
    ALTER TABLE platform.platform_events
      ADD CONSTRAINT test_refuse_admin_mode_entered CHECK (action <> 'admin_mode_entered') NOT VALID
    """)

    refused = step_up(conn)

    assert %{"error" => %{"code" => "audit_unavailable"}} = json_response(refused, 503)
    assert get_session(refused, :admin_mode_expires_at) == nil
    assert session(refused)["data"]["admin_mode"] == false
    assert entered_events() == []

    assert %{"error" => %{"code" => "admin_mode_required"}} =
             refused |> recycle() |> get("/api/v1/admin/organizations") |> json_response(403)
  end

  test "the step-up checks the environment password, then enters admin mode with an audited expiry" do
    conn = sign_in()

    assert %{"error" => %{"code" => "password_incorrect"}} =
             conn |> step_up("not-the-environment-password") |> json_response(422)

    assert entered_events() == []

    entered = step_up(conn)
    assert %{"data" => %{"expires_at" => expires_at}} = json_response(entered, 200)
    {:ok, expires, 0} = DateTime.from_iso8601(expires_at)
    assert_in_delta DateTime.diff(expires, DateTime.utc_now()), 3600, 5

    data = session(entered)["data"]
    assert data["admin_mode"] == true
    assert data["admin_mode_expires_at"] == expires_at
    assert "platform_admin" in data["capabilities"]

    assert entered |> recycle() |> get("/api/v1/admin/organizations") |> json_response(200)

    assert [event] = entered_events()
    assert event.actor_id == @user_id
    assert event.details == %{"expires_at" => expires_at}
  end

  test "admin mode the environment admin entered ends at its expiry" do
    ttl = Application.get_env(:cadence_web, :admin_mode_ttl_seconds)
    Application.put_env(:cadence_web, :admin_mode_ttl_seconds, 2)

    on_exit(fn ->
      if ttl,
        do: Application.put_env(:cadence_web, :admin_mode_ttl_seconds, ttl),
        else: Application.delete_env(:cadence_web, :admin_mode_ttl_seconds)
    end)

    entered = step_up(sign_in())
    assert %{"data" => %{"expires_at" => expires_at}} = json_response(entered, 200)
    assert session(entered)["data"]["admin_mode"] == true

    {:ok, expires, 0} = DateTime.from_iso8601(expires_at)

    Process.sleep(
      max(DateTime.to_unix(expires, :millisecond) - System.system_time(:millisecond) + 50, 0)
    )

    data = session(entered)["data"]
    assert data["admin_mode"] == false
    assert data["admin_mode_expires_at"] == nil
    refute "platform_admin" in data["capabilities"]

    assert %{"error" => %{"code" => "admin_mode_required"}} =
             entered |> recycle() |> get("/api/v1/admin/organizations") |> json_response(403)
  end
end
