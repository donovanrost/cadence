defmodule CadenceWeb.Console.SourceEndpointRelayAPITest do
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias CadenceWeb.{MissionReadModelFixtures, TestFixtures}

  @path "relay.origin_spacecraft_ids"

  setup do
    org = TestFixtures.persist_org!()
    author = TestFixtures.persist_user!()
    reviewer = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(author, org, role: :organization_admin)
    TestFixtures.grant_membership!(reviewer, org, role: :organization_admin)
    mission = TestFixtures.persist_mission!(org)
    config = Application.get_env(:cadence_management, :activation_governance, [])
    Application.put_env(:cadence_management, :activation_governance, approval_required: true)
    on_exit(fn -> Application.put_env(:cadence_management, :activation_governance, config) end)

    context = %{
      org: org.organization_id,
      mission: mission.mission_id,
      author: author,
      reviewer: reviewer,
      base: "/api/v1/missions/#{mission.mission_id}"
    }

    delivery = spacecraft!(context, "Relay spacecraft", 10)
    origin = spacecraft!(context, "Origin spacecraft", 20)
    endpoint = create!(context, delivery, "Relay receiver")

    Map.merge(context, %{delivery: delivery, origin: origin, endpoint: endpoint})
  end

  test "a reviewed declaration is persisted and its comparison names each origin and SCID", c do
    schema =
      c.author
      |> TestFixtures.member_conn()
      |> get(c.base <> "/config/kinds/source_endpoint/schema")
      |> json_response(200)

    assert [
             %{"path" => "source_ref", "label" => "Provider spacecraft reference"},
             %{"path" => @path, "label" => "Relay origin spacecraft"}
           ] = Enum.map(schema["data"]["fields"], &Map.take(&1, ["path", "label"]))

    staged = stage!(c, op(c.endpoint, @path, [c.origin, c.delivery, c.origin]))
    assert read(c)["relay"] == nil

    preview = request(c.author, set_path(c, staged) <> "/preview", %{}, 200)
    assert preview["verdict"] == "go"

    assert [
             %{
               "entity_name" => "Relay receiver",
               "fields" => [
                 %{
                   "path" => @path,
                   "label" => "Relay origin spacecraft",
                   "before_label" => "No relay origins",
                   "after_label" => "Origin spacecraft (SCID 20)"
                 }
               ]
             }
           ] = preview["diffs"]

    approve!(c, staged)
    assert read(c)["relay"] == %{"origin_spacecraft_ids" => [c.origin]}

    approve!(c, stage!(c, op(c.endpoint, @path, [])))
    assert read(c)["relay"] == nil

    approve!(c, stage!(c, op(c.endpoint, @path, [c.origin])))
    approve!(c, stage!(c, op(c.endpoint, "relay", nil)))
    assert read(c)["relay"] == nil
  end

  test "preview refuses unknown origins and origins in another organization", c do
    org = TestFixtures.persist_org!()
    mission = TestFixtures.persist_mission!(org)
    foreign = spacecraft!(%{org: org.organization_id, mission: mission.mission_id}, "Foreign", 30)

    for id <- ["unknown-spacecraft", foreign] do
      assert_error(c, [c.origin, id], "relay_origin_not_in_mission")
    end
  end

  test "preview and approval refuse a relay origin without a SCID", c do
    no_scid = spacecraft!(c, "Unconfigured origin", nil)
    assert_error(c, [c.origin, no_scid], "relay_origin_without_scid")

    staged = stage!(c, op(c.endpoint, @path, [c.origin]))
    version = submit!(c, staged)

    assert {:ok, origin} = SpacecraftStore.fetch_spacecraft(c.org, c.mission, c.origin)
    assert {:ok, %{scid: nil}} = SpacecraftStore.update_spacecraft(c.org, %{origin | scid: nil})

    review = %{"decision" => "approve", "expected_version" => version}
    result = request(c.reviewer, set_path(c, staged) <> "/review", review, 422)
    assert %{"error" => %{"code" => "checks_failed", "details" => preview}} = result
    assert_preview_error(preview, "relay_origin_without_scid")
    assert read(c)["relay"] == nil
  end

  test "relay is unavailable on direct creation, and the kind edits only relay and the provider ref",
       c do
    params = %{
      "source_endpoint" => %{
        "source_ref" => "no-direct-relay",
        "relay" => %{"origin_spacecraft_ids" => [c.origin]}
      }
    }

    result = request(c.author, c.base <> "/source-endpoints", params, 422)
    assert result["error"]["details"] == %{"field" => "relay", "reason" => "requires_change_set"}

    create = %{"action" => "create", "kind" => "source_endpoint", "document" => %{}}
    delete = %{"action" => "delete", "kind" => "source_endpoint", "entity_id" => c.endpoint}

    for invalid <- [create, delete, op(c.endpoint, "display_name", "Other name")] do
      assert %{"error" => %{"details" => %{"errors" => [_ | _]}}} =
               request(
                 c.author,
                 c.base <> "/config/stage",
                 %{"summary" => "Invalid", "ops" => [invalid]},
                 422
               )
    end
  end

  defp assert_error(c, origins, code) do
    preview =
      request(
        c.author,
        c.base <> "/config/preview",
        %{"ops" => [op(c.endpoint, @path, origins)]},
        200
      )

    assert_preview_error(preview, code)
    assert read(c)["relay"] == nil
  end

  defp assert_preview_error(preview, code) do
    assert preview["verdict"] == "no_go"
    validation = Enum.find(preview["checks"], &(&1["key"] == "validation"))
    assert [%{"errors" => [%{"path" => @path, "code" => ^code}]}] = validation["items"]
  end

  # #1191: the provider's name for a spacecraft lives on the endpoint its routes deliver to,
  # the managed one, and is set through the reviewed kind. Route ensure keeps it.
  test "a reviewed provider spacecraft reference is set on the managed endpoint and kept", c do
    managed = SourceEndpoints.managed_source_endpoint_id(c.delivery)
    craft = SpacecraftStore.fetch_spacecraft(c.org, c.mission, c.delivery) |> elem(1)
    {:ok, _} = SourceEndpoints.ensure_managed_source_endpoint(c.org, craft)

    staged = stage!(c, op(managed, "source_ref", "  EARENDIL-010  "))
    preview = request(c.author, set_path(c, staged) <> "/preview", %{}, 200)

    assert [
             %{
               "fields" => [
                 %{
                   "path" => "source_ref",
                   "label" => "Provider spacecraft reference",
                   "after" => "EARENDIL-010"
                 }
               ]
             }
           ] = preview["diffs"]

    approve!(c, staged)
    assert read(c, managed)["source_ref"] == "EARENDIL-010"

    # Every route materialization re-ensures the managed endpoint; the reference survives.
    {:ok, _} = SourceEndpoints.ensure_managed_source_endpoint(c.org, craft)
    :ok = SourceEndpoints.ensure_managed_source_endpoints(c.org, c.mission, [craft])
    assert read(c, managed)["source_ref"] == "EARENDIL-010"

    assert %{"error" => %{"details" => %{"errors" => [%{"path" => "source_ref"}]}}} =
             request(
               c.author,
               c.base <> "/config/stage",
               %{"summary" => "Blank", "ops" => [op(managed, "source_ref", "   ")]},
               422
             )
  end

  # platform-eng on #1196: the reference is unique per spacecraft. A duplicate is a field error
  # on source_ref (the state the old seeded TT&C endpoints leave), never a failed write.
  test "a provider reference another endpoint of the spacecraft holds is refused on the field",
       c do
    managed = SourceEndpoints.managed_source_endpoint_id(c.delivery)
    craft = SpacecraftStore.fetch_spacecraft(c.org, c.mission, c.delivery) |> elem(1)
    {:ok, _} = SourceEndpoints.ensure_managed_source_endpoint(c.org, craft)

    # The fixture endpoint already holds "relay-rx" for this spacecraft: a NO-GO preview.
    duplicate = stage!(c, op(managed, "source_ref", "relay-rx"))
    preview = request(c.author, set_path(c, duplicate) <> "/preview", %{}, 200)
    assert preview["verdict"] == "no_go"
    validation = Enum.find(preview["checks"], &(&1["key"] == "validation"))

    assert [%{"errors" => [%{"path" => "source_ref", "code" => "source_ref_taken"}]}] =
             validation["items"]

    assert read(c, managed)["source_ref"] == nil

    # Two endpoints of the craft given one new reference in one set: the set's own preview runs
    # its ops in order, so the second sees the first and submit is refused, nothing written.
    ops = [op(managed, "source_ref", "SHARED-REF"), op(c.endpoint, "source_ref", "SHARED-REF")]

    staged =
      request(c.author, c.base <> "/config/stage", %{"summary" => "Both", "ops" => ops}, 201)

    preview = request(c.author, set_path(c, staged) <> "/preview", %{}, 200)
    assert preview["verdict"] == "no_go"
    validation = Enum.find(preview["checks"], &(&1["key"] == "validation"))

    assert Enum.any?(
             validation["items"],
             &match?(%{"errors" => [%{"code" => "source_ref_taken"}]}, &1)
           )

    submit = %{"reason" => "Both", "expected_version" => staged["version"]}
    request(c.author, set_path(c, staged) <> "/submit", submit, 422)

    assert read(c, managed)["source_ref"] == nil
    assert read(c)["source_ref"] == "relay-rx"
  end

  # #1194's move: one reviewed set clears the old endpoint's reference, then gives the same
  # reference to the managed endpoint. The order within the set makes it valid.
  test "one reviewed set moves a provider reference from an old endpoint to the managed one", c do
    managed = SourceEndpoints.managed_source_endpoint_id(c.delivery)
    craft = SpacecraftStore.fetch_spacecraft(c.org, c.mission, c.delivery) |> elem(1)
    {:ok, _} = SourceEndpoints.ensure_managed_source_endpoint(c.org, craft)
    assert read(c)["source_ref"] == "relay-rx"

    ops = [op(c.endpoint, "source_ref", nil), op(managed, "source_ref", "relay-rx")]

    staged =
      request(c.author, c.base <> "/config/stage", %{"summary" => "Move", "ops" => ops}, 201)

    preview = request(c.author, set_path(c, staged) <> "/preview", %{}, 200)
    assert preview["verdict"] == "go"

    approve!(c, staged)
    assert read(c, managed)["source_ref"] == "relay-rx"
    assert read(c)["source_ref"] == nil
  end

  # A provider identifies a spacecraft by this name: two spacecraft of the mission can't share it.
  test "a provider name another spacecraft's managed endpoint uses is refused with its name", c do
    for id <- [c.delivery, c.origin] do
      craft = SpacecraftStore.fetch_spacecraft(c.org, c.mission, id) |> elem(1)
      {:ok, _} = SourceEndpoints.ensure_managed_source_endpoint(c.org, craft)
    end

    first = SourceEndpoints.managed_source_endpoint_id(c.origin)
    second = SourceEndpoints.managed_source_endpoint_id(c.delivery)
    approve!(c, stage!(c, op(first, "source_ref", "PROVIDER-1")))

    staged = stage!(c, op(second, "source_ref", "PROVIDER-1"))
    preview = request(c.author, set_path(c, staged) <> "/preview", %{}, 200)
    assert preview["verdict"] == "no_go"
    validation = Enum.find(preview["checks"], &(&1["key"] == "validation"))

    origin = c.origin

    assert [
             %{
               "errors" => [
                 %{
                   "path" => "source_ref",
                   "code" => "source_ref_used_by_spacecraft",
                   "message" => "Origin spacecraft already uses this provider name.",
                   "details" => %{
                     "spacecraft_id" => ^origin,
                     "spacecraft_name" => "Origin spacecraft"
                   }
                 }
               ]
             }
           ] = validation["items"]

    assert read(c, second)["source_ref"] == nil
  end

  defp spacecraft!(c, name, scid) do
    MissionReadModelFixtures.persist_api_spacecraft!(c.org, c.mission, %{
      display_name: name,
      scid: scid
    }).spacecraft_id
  end

  defp create!(c, craft, label) do
    request(
      c.author,
      c.base <> "/spacecraft/#{craft}/source-endpoints",
      %{"source_endpoint" => %{"source_ref" => "relay-rx", "display_name" => label}},
      201
    )["source_endpoint_id"]
  end

  defp read(c, endpoint \\ nil) do
    c.author
    |> TestFixtures.member_conn()
    |> get(c.base <> "/source-endpoints/" <> (endpoint || c.endpoint))
    |> json_response(200)
    |> Map.fetch!("data")
  end

  defp op(endpoint, path, value) do
    %{
      "kind" => "source_endpoint",
      "action" => "update",
      "entity_id" => endpoint,
      "changes" => [%{"path" => path, "value" => value}]
    }
  end

  defp stage!(c, op) do
    request(
      c.author,
      c.base <> "/config/stage",
      %{"summary" => "Declare relay", "ops" => [op]},
      201
    )
  end

  defp approve!(c, staged) do
    version = submit!(c, staged)
    review = %{"decision" => "approve", "expected_version" => version}

    assert %{"state" => "applied"} =
             request(c.reviewer, set_path(c, staged) <> "/review", review, 200)
  end

  defp submit!(c, staged) do
    path = set_path(c, staged)
    submit = %{"reason" => "Review relay declaration", "expected_version" => staged["version"]}

    assert %{"state" => "in_review", "version" => version} =
             request(c.author, path <> "/submit", submit, 200)

    version
  end

  defp set_path(c, staged), do: c.base <> "/config/change-sets/" <> staged["change_set_id"]

  defp request(user, path, body, status) do
    response = user |> TestFixtures.member_conn() |> post(path, body) |> json_response(status)
    Map.get(response, "data", response)
  end
end
