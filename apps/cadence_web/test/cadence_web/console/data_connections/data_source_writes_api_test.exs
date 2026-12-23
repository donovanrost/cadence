defmodule CadenceWeb.Console.DataConnections.DataSourceWritesAPITest do
  @moduledoc "L11 data-source writes and reads (docs/apogee/api/setup.md §Data sources (L11))."
  use CadenceWeb.ConnCase, async: false

  @moduletag :capture_log

  alias Cadence.DataConnections.DataSourceCredentials
  alias Cadence.DataConnections.DataSources
  alias Cadence.Flight.DataSources.{DataBinding, DataSource}
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(user, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    %{org: org, user: user, mission: mission, conn: TestFixtures.member_conn(user)}
  end

  defp api(c, path), do: "/api/v1/missions/#{c.mission.mission_id}" <> path

  defp register!(c, name) do
    c.conn
    |> post(api(c, "/data-sources"), %{
      "display_name" => name,
      "logical_source" => "telemetry",
      "kind" => "managed_tsdb",
      "isolation_level" => "mission_isolated",
      "storage" => "questdb"
    })
    |> json_response(201)
    |> get_in(["data", "source"])
  end

  test "R1 options are words, with what each kind needs", c do
    data =
      c.conn |> get(api(c, "/data-sources/options")) |> json_response(200) |> Map.fetch!("data")

    assert [_ | _] = data["logical_sources"]
    assert Enum.any?(data["logical_sources"], &(&1["key"] == "telemetry"))

    assert %{"key" => "byo_tsdb", "requires_credentials" => true} =
             Enum.find(data["kinds"], &(&1["key"] == "byo_tsdb"))

    assert Enum.all?(data["isolation_levels"]["managed_tsdb"], &is_binary(&1["label"]))
  end

  test "W1 registers under an opaque id; W2 disable/enable with 409 on the same state; D1 permissions",
       c do
    source = register!(c, "Bus history")
    id = source["id"]

    assert %{
             "id" => "data_source_" <> _random,
             "display_name" => "Bus history",
             "state" => "enabled",
             "shared" => false,
             "kind" => "managed_tsdb",
             "isolation_level" => "mission_isolated",
             "storage" => "questdb",
             "logical_source" => %{"key" => "telemetry"}
           } = source

    # The same name again is another source with its own opaque id.
    assert %{"id" => "data_source_" <> _, "display_name" => "Bus history"} =
             again = register!(c, "Bus history")

    assert again["id"] != id

    assert %{"data" => %{"source" => %{"state" => "disabled"}}} =
             c.conn |> post(api(c, "/data-sources/#{id}/disable")) |> json_response(200)

    assert %{"error" => %{"code" => "data_source_state", "details" => %{"state" => "disabled"}}} =
             c.conn |> post(api(c, "/data-sources/#{id}/disable")) |> json_response(409)

    assert %{"data" => %{"source" => %{"state" => "enabled"}}} =
             c.conn |> post(api(c, "/data-sources/#{id}/enable")) |> json_response(200)

    assert %{"data" => %{"permissions" => ["data_sources.manage"]}} =
             c.conn |> get(api(c, "/data-sources")) |> json_response(200)

    assert %{"error" => %{"details" => %{"field" => "display_name"}}} =
             c.conn
             |> post(api(c, "/data-sources"), %{"display_name" => " ", "kind" => "managed_tsdb"})
             |> json_response(422)
  end

  # #1292: the id was made from the name and checked against every organization's sources, so
  # `bus_history_2` told one tenant that another had a "Bus history".
  test "W1 in two organizations with the same name: neither answer depends on the other", c do
    other_org = TestFixtures.persist_org!()
    other_user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(other_user, other_org, role: :organization_admin)
    other_mission = TestFixtures.persist_mission!(other_org)

    other = %{c | conn: TestFixtures.member_conn(other_user), mission: other_mission}

    theirs = register!(other, "Bus history")
    ours = register!(c, "Bus history")

    comparable = &Map.drop(&1, ["id"])
    assert comparable.(ours) == comparable.(theirs)

    for source <- [ours, theirs] do
      assert source["id"] =~ ~r/\Adata_source_[a-z2-7]{26}\z/
    end

    assert ours["id"] != theirs["id"]

    # Each organization sees only its own; the other's id is unknown to it.
    assert %{"error" => %{"code" => "data_source_not_found"}} =
             c.conn |> get(api(c, "/data-sources/#{theirs["id"]}")) |> json_response(404)

    assert %{"data" => %{"sources" => sources}} =
             c.conn |> get(api(c, "/data-sources")) |> json_response(200)

    assert ours["id"] in Enum.map(sources, & &1["id"])
    refute theirs["id"] in Enum.map(sources, & &1["id"])
  end

  # #1295: a credential reference is the organization's own name for its secret. It was a global
  # key, so a second organization registering the same name got no reference and a source that
  # couldn't resolve its credentials.
  test "W1 in two organizations with the same credential reference: each gets its own", c do
    other_org = TestFixtures.persist_org!()
    other_user = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(other_user, other_org, role: :organization_admin)
    other_mission = TestFixtures.persist_mission!(other_org)
    other = %{c | conn: TestFixtures.member_conn(other_user), mission: other_mission}

    theirs = register_byo!(other, "Customer QuestDB", "mission_isolated")
    ours = register_byo!(c, "Customer QuestDB", "mission_isolated")

    comparable = &Map.drop(&1, ["id"])
    assert comparable.(ours) == comparable.(theirs)

    for {org, source} <- [{c.org, ours}, {other_org, theirs}] do
      assert {:ok, reference} =
               DataSourceCredentials.fetch_reference(
                 org.organization_id,
                 "secret://l11-test/mission_isolated"
               )

      assert reference.data_source_id == source["id"]
    end
  end

  test "R2 shows the source with its bindings and runs; unknown is 404", c do
    %{"id" => id} = register!(c, "Bus history")

    assert %{"data" => %{"source" => %{"id" => ^id}, "bindings" => [], "runs" => []}} =
             c.conn |> get(api(c, "/data-sources/#{id}")) |> json_response(200)

    assert %{"error" => %{"code" => "data_source_not_found"}} =
             c.conn |> get(api(c, "/data-sources/nope")) |> json_response(404)
  end

  test "tsdb_actions lists the backend operations a source takes; others are 409 data_source_state",
       c do
    managed = register!(c, "Bus history")
    assert managed["tsdb_actions"] == []

    assert %{
             "error" => %{
               "code" => "data_source_state",
               "message" => "This source is managed by Cadence" <> _,
               "details" => %{"state" => "managed"}
             }
           } =
             c.conn
             |> post(api(c, "/data-sources/#{managed["id"]}/tsdb/provision"))
             |> json_response(409)

    owned = register_byo!(c, "Customer QuestDB", "customer_owned")
    assert owned["tsdb_actions"] == []

    assert %{"error" => %{"details" => %{"state" => "customer_owned"}}} =
             c.conn
             |> post(api(c, "/data-sources/#{owned["id"]}/tsdb/reconcile"))
             |> json_response(409)

    dedicated = register_byo!(c, "Mission QuestDB", "mission_isolated")
    assert dedicated["tsdb_actions"] == ["provision", "reconcile", "deprovision"]

    assert %{"data" => %{"source" => %{"tsdb_actions" => ["provision" | _]}}} =
             c.conn |> get(api(c, "/data-sources/#{dedicated["id"]}")) |> json_response(200)

    assert c.conn
           |> post(api(c, "/data-sources/#{dedicated["id"]}/tsdb/provision"))
           |> json_response(202)
  end

  defp register_byo!(c, name, isolation_level) do
    c.conn
    |> post(api(c, "/data-sources"), %{
      "display_name" => name,
      "logical_source" => "telemetry",
      "kind" => "byo_tsdb",
      "isolation_level" => isolation_level,
      "storage" => "questdb",
      "credentials_ref" => "secret://l11-test/#{isolation_level}"
    })
    |> json_response(201)
    |> get_in(["data", "source"])
  end

  test "a platform-shared source is read-only for a mission operator (403 platform_source)", c do
    {:ok, _shared} =
      DataSources.persist_data_source(%DataSource{
        data_source_id: "shared_store_#{System.unique_integer([:positive])}",
        owner: :cadence,
        kind: :managed_tsdb,
        adapter: Cadence.Workspace.Dashboards.Sources.Telemetry,
        isolation_level: :shared,
        capabilities: %{latest?: true},
        metadata: %{storage: :questdb}
      })

    [shared | _] =
      c.conn
      |> get(api(c, "/data-sources"))
      |> json_response(200)
      |> get_in(["data", "sources"])
      |> Enum.filter(& &1["shared"])

    assert %{"error" => %{"code" => "platform_source"}} =
             c.conn |> post(api(c, "/data-sources/#{shared["id"]}/disable")) |> json_response(403)
  end

  test "W3 switches a binding, refusing a stale expectation (409 binding_changed)", c do
    %{"id" => primary} = register!(c, "Primary")
    %{"id" => secondary} = register!(c, "Secondary")

    {:ok, _binding} =
      DataSources.persist_data_binding(%DataBinding{
        binding_id: "binding-#{System.unique_integer([:positive])}",
        organization_id: c.org.organization_id,
        mission_id: c.mission.mission_id,
        realm: "flight",
        logical_source: :telemetry,
        data_source_id: primary
      })

    [binding] =
      c.conn
      |> get(api(c, "/data-sources/#{primary}"))
      |> json_response(200)
      |> get_in(["data", "bindings"])

    path = api(c, "/data-source-bindings/#{binding["id"]}")

    assert %{
             "error" => %{
               "code" => "binding_changed",
               "details" => %{"current_data_source_id" => ^primary}
             }
           } =
             c.conn
             |> put(path, %{"data_source_id" => secondary, "expected_data_source_id" => "other"})
             |> json_response(409)

    assert %{"data" => %{"binding" => %{"data_source_id" => ^secondary, "status" => "active"}}} =
             c.conn
             |> put(path, %{
               "data_source_id" => secondary,
               "expected_data_source_id" => primary
             })
             |> json_response(200)
  end

  describe "D1: data_sources.manage agrees with the write, per role (#1160)" do
    setup c do
      member = TestFixtures.persist_user!()
      TestFixtures.grant_membership!(member, c.org, role: :member)
      Map.put(c, :member_conn, TestFixtures.member_conn(member))
    end

    defp register(conn, c),
      do:
        post(conn, api(c, "/data-sources"), %{
          "display_name" => "Agreement probe",
          "logical_source" => "telemetry",
          "kind" => "managed_tsdb",
          "isolation_level" => "mission_isolated",
          "storage" => "questdb"
        })

    defp advertised(conn, c),
      do:
        conn
        |> get(api(c, "/data-sources"))
        |> json_response(200)
        |> get_in(["data", "permissions"])

    test "an organization admin is advertised the permission and the write passes", c do
      assert advertised(c.conn, c) == ["data_sources.manage"]
      assert c.conn |> register(c) |> json_response(201)
    end

    test "a plain member is shown no permission, and the write is refused", c do
      assert advertised(c.member_conn, c) == []
      assert c.member_conn |> register(c) |> json_response(403)
    end
  end
end
