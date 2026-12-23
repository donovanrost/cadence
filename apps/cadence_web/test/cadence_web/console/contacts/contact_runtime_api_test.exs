defmodule CadenceWeb.Console.Contacts.ContactRuntimeAPITest do
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.MissionRuntime.Engine
  alias Cadence.Platform.Auth
  alias Cadence.Platform.Auth.ServiceIdentity
  alias Cadence.Platform.Organizations
  alias CadenceWeb.{MissionReadModelFixtures, TestFixtures}

  setup %{conn: conn} do
    fixture = MissionReadModelFixtures.bootstrap(conn)
    {:ok, organization} = Organizations.fetch_organization(fixture.organization_id)
    admin = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(admin, organization, role: :organization_admin)

    {:ok, %{api_token: service_token}} =
      Auth.issue_service_identity(
        ServiceIdentity.new(%{
          service_identity_id: "runtime-simulator-service",
          organization_id: fixture.organization_id,
          mission_id: fixture.mission_id,
          display_name: "Runtime simulator",
          capabilities: [:mission_admin]
        }),
        MissionReadModelFixtures.organization_admin_scope(fixture.organization_id)
      )

    {:ok, source} =
      SourceEndpoints.create_source_endpoint(fixture.organization_id, fixture.mission_id, %{
        source_ref: "source-runtime-api"
      })

    contact =
      MissionReadModelFixtures.persist_active_uplink_contact_for_command_release(
        fixture.organization_id,
        fixture.mission_id,
        source.source_endpoint_id
      )

    [path] = contact.paths

    prefix =
      "/api/v1/missions/#{fixture.mission_id}/realized-contacts/#{contact.realized_contact_id}"

    Map.merge(fixture, %{
      session: TestFixtures.member_session_token!(admin),
      service_token: service_token,
      contact: contact,
      runtime_path: prefix <> "/runtime",
      path: path,
      path_runtime_path: prefix <> "/paths/#{path.path_id}/runtime"
    })
  end

  test "a mission administrator reads both runtime snapshots with a session", context do
    conn = Plug.Test.init_test_session(build_conn(), %{user_session_token: context.session})
    contact_id = context.contact.realized_contact_id
    path_id = context.path.path_id

    assert %{"data" => %{"realized_contact_id" => ^contact_id, "path_count" => 1}} =
             conn |> get(context.runtime_path) |> json_response(200)

    assert %{"data" => %{"realized_contact_id" => ^contact_id, "path_id" => ^path_id}} =
             conn |> get(context.path_runtime_path) |> json_response(200)
  end

  test "an authorized service can read only the path runtime", context do
    conn = MissionReadModelFixtures.authorize(build_conn(), context.service_token)
    path_id = context.path.path_id

    assert %{"data" => %{"path_id" => ^path_id, "direction" => "uplink"}} =
             conn |> get(context.path_runtime_path) |> json_response(200)

    assert %{"error" => %{"code" => "service_not_allowed"}} =
             conn |> get(context.runtime_path) |> json_response(403)

    assert %{"error" => %{"code" => "path_runtime_not_running"}} =
             conn
             |> get(String.replace(context.path_runtime_path, path_id, "missing-path"))
             |> json_response(404)
  end

  # #1291: a snapshot is a read; it never starts the mission's runtime or a contact.
  test "a contact that isn't running reads as not running and is not started", context do
    session = Plug.Test.init_test_session(build_conn(), %{user_session_token: context.session})
    contact_id = context.contact.realized_contact_id
    runtime_path = String.replace(context.runtime_path, contact_id, "missing-contact")
    path_runtime_path = String.replace(context.path_runtime_path, contact_id, "missing-contact")

    assert %{"error" => %{"code" => "realized_contact_runtime_not_running"}} =
             session |> get(runtime_path) |> json_response(404)

    assert %{"error" => %{"code" => "realized_contact_runtime_not_running"}} =
             session |> get(path_runtime_path) |> json_response(404)

    refute Engine.realized_contact_running?(context.mission_id, "missing-contact")
  end

  test "a mission whose runtime isn't running reads as not running and is not started",
       context do
    assert :ok = Engine.stop_mission(context.mission_id)
    refute context.mission_id in Engine.running_mission_ids()
    session = Plug.Test.init_test_session(build_conn(), %{user_session_token: context.session})
    service = MissionReadModelFixtures.authorize(build_conn(), context.service_token)

    assert %{"error" => %{"code" => "mission_runtime_not_running"}} =
             session |> get(context.runtime_path) |> json_response(404)

    assert %{"error" => %{"code" => "mission_runtime_not_running"}} =
             session |> get(context.path_runtime_path) |> json_response(404)

    # The read-only service bearer's route (service_access.ex) starts nothing either.
    assert %{"error" => %{"code" => "mission_runtime_not_running"}} =
             service |> get(context.path_runtime_path) |> json_response(404)

    refute context.mission_id in Engine.running_mission_ids()
  end
end
