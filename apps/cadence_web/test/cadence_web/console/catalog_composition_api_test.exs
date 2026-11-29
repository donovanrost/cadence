defmodule CadenceWeb.Console.CatalogCompositionAPITest do
  use CadenceWeb.ConnCase, async: false

  alias Cadence.Catalog.CompositionPins
  alias Cadence.MissionModels
  alias Cadence.MissionModels.Compositions
  alias Cadence.SpacecraftStore.Overrides
  alias CadenceWeb.TestFixtures

  setup do
    org = TestFixtures.persist_org!()
    mission = TestFixtures.persist_mission!(org)
    admin = TestFixtures.persist_user!(display_name: "Composer")
    member = TestFixtures.persist_user!()
    TestFixtures.grant_membership!(admin, org, role: :organization_admin)
    TestFixtures.grant_membership!(member, org)

    previous = Application.get_env(:cadence, :activation_governance, [])
    Application.put_env(:cadence, :activation_governance, approval_required: false)
    on_exit(fn -> Application.put_env(:cadence, :activation_governance, previous) end)

    context = %{
      org: org,
      mission: mission,
      admin: admin,
      member: member,
      database: TestFixtures.persist_catalog_database!(mission),
      base: "/api/v1/missions/#{mission.mission_id}"
    }

    Map.merge(context, %{
      bus: import!(context, "BUS", ["mode"]),
      payload: import!(context, "PAYLOAD", ["power", "voltage"])
    })
  end

  test "permission denial precedes validation and composition reads", c do
    assert "config.compose" in read(c, "/config")["data"]["permissions"]
    refute "config.compose" in read(c, "/config", 200, c.member)["data"]["permissions"]

    {responses, queries} =
      measure(fn ->
        ops = [%{"kind" => "mission_model_composition", "action" => "create", "document" => %{}}]

        [
          post_json(c, "/config/preview", %{"ops" => ops}, 403, c.member),
          post_json(c, "/config/stage", %{"summary" => "Test", "ops" => ops}, 403, c.member)
        ]
      end)

    assert Enum.all?(responses, &(&1["error"]["code"] == "config_compose_forbidden"))
    refute Enum.any?(queries, &String.contains?(&1, ["mission_model_", "mission_config_changes"]))
    assert read(c, "/config")["data"]["change_set"] == nil
    assert [_, _] = read(c, "/catalog/layers", 200, c.member)["data"]["layers"]
  end

  test "the re-key HOLD comes from saved pins and the applied result comes from its revision",
       c do
    craft = TestFixtures.persist_spacecraft!(c.mission, scid: 7)

    {:ok, _override} =
      Overrides.put(
        c.org.organization_id,
        c.mission.mission_id,
        craft.spacecraft_id,
        "composition_id",
        c.payload.composition
      )

    op = compose([{c.bus.layer, "/"}, {c.payload.layer, "/ payload"}])
    assert_field_error(c, op, "mount_invalid", %{"index" => 1})

    op = compose([{c.bus.layer, "/"}, {c.payload.layer, "/payload"}])
    preview = preview(c, op)
    assert preview["verdict"] == "hold", inspect(preview["checks"])
    assert [item] = checks(preview, "mm_rekey")
    assert item["details"]["layer"] == c.payload.layer
    assert item["details"]["from"] == "/"
    assert item["details"]["to"] == "/payload"
    assert item["details"]["compositions_count"] == 1

    path = rekey_path(c.payload.layer, "/", "/payload")
    names = read(c, path)
    assert names["data"]["identities"] == item["details"]["identities"]
    assert names["meta"]["total"] == item["details"]["identities_count"]

    staged = stage(c, op)
    set = "/config/change-sets/" <> staged["change_set_id"]
    params = %{"reason" => "Reviewed the moved names", "expected_version" => staged["version"]}

    assert %{"error" => %{"code" => "holds_not_acknowledged"}} =
             post_json(c, set <> "/submit", params, 422)

    assert %{"state" => "applied", "revision" => revision, "compositions" => [composition]} =
             post_json(c, set <> "/submit", Map.put(params, "acknowledged_holds", true), 200)[
               "data"
             ]

    assert %{"composition_id" => id, "number" => number, "effective_revision_id" => model} =
             composition

    assert id ==
             Compositions.id(c.org.organization_id, c.mission.mission_id, [
               {c.bus.layer, "/"},
               {c.payload.layer, "/payload"}
             ])

    assert is_integer(number)
    assert is_binary(model)

    entries = read(c, "/config/revisions/#{revision}")["data"]["entries"]
    assert [entry] = Enum.filter(entries, &(&1["kind"] == "mission_model_composition"))
    assert entry["entity_id"] == id
    assert Map.take(entry["after"], Map.keys(composition)) == composition

    detail = read(c, "/catalog/compositions/#{id}")["data"]
    assert Map.take(detail, Map.keys(composition)) == composition
    assert detail["approval"] == "pending"
    assert detail["created_by"]["id"] == c.admin.user_id
    assert Enum.map(detail["imported_layers"], & &1["mount"]) == ["/", "/payload"]

    assert_field_error(c, op, "composition_exists", %{"composition_id" => id, "number" => number})
  end

  test "the create field errors identify malformed, repeated, foreign and out-of-bounds selections",
       c do
    assert_field_error(c, compose([]), "composition_empty", %{})

    assert_field_error(
      c,
      compose(List.duplicate({c.bus.layer, "/"}, 9)),
      "composition_too_many_catalogs",
      %{"max" => 8}
    )

    assert_field_error(c, compose([{c.bus.layer, "foo"}]), "mount_invalid", %{"index" => 0})
    assert_field_error(c, compose([{c.bus.layer, "/a.b"}]), "mount_invalid", %{"index" => 0})

    assert_field_error(c, compose([{c.bus.layer, "/a/b/c/d/e"}]), "mount_too_deep", %{
      "index" => 0,
      "max" => 4
    })

    assert_field_error(
      c,
      compose([{c.bus.layer, "/"}, {c.payload.layer, "/"}]),
      "primary_mount_taken",
      %{"index" => 1}
    )

    assert_field_error(
      c,
      compose([{c.bus.layer, "/"}, {c.bus.layer, "/payload"}]),
      "composition_layer_repeated",
      %{"index" => 1}
    )

    unknown = preview(c, compose([{c.bus.layer, "/"}, {"layer-other", "/payload"}]))
    assert unknown["verdict"] == "no_go"

    assert [%{"code" => "composition_layer_unknown", "details" => %{"index" => 1}}] =
             for(
               check <- unknown["checks"],
               item <- check["items"],
               error <- item["errors"] || [],
               do: error
             )
  end

  test "mount collisions name both catalogs and prevent applying", c do
    preview = preview(c, compose([{c.bus.layer, "/bus"}, {c.payload.layer, "/bus/sub"}]))
    assert preview["verdict"] == "no_go"
    assert [%{"details" => %{"against" => against}}] = checks(preview, "mm_mount_collision")

    assert %{"kind" => "layer", "layer_id" => layer, "catalog_revision" => %{"id" => id}} =
             against

    assert layer == c.payload.layer
    assert id == c.payload.catalog

    {:ok, model} =
      MissionModels.fetch_layer(c.org.organization_id, c.mission.mission_id, c.bus.layer)

    [top | _] =
      for decl <- model.declarations,
          [top | _] <- [String.split(decl.qualified_name, "/", trim: true)],
          do: top

    preview = preview(c, compose([{c.bus.layer, "/"}, {c.payload.layer, "/" <> top}]))
    assert preview["verdict"] == "no_go"
    assert [%{"details" => %{"against" => against}}] = checks(preview, "mm_mount_collision")

    assert %{"kind" => "primary_name", "name" => ^top, "catalog_revision" => %{"id" => id}} =
             against

    assert id == c.bus.catalog
  end

  test "a blocking base compile is a NO-GO and writes no effective revision", c do
    conflicting = import!(c, "PAYLOAD2", ["mode"])
    refs = [{c.bus.layer, "/bus"}, {conflicting.layer, "/payload"}]
    preview = preview(c, compose(refs))
    assert preview["verdict"] == "no_go"

    assert [%{"details" => %{"code" => "MM_TARGET_NAME_COLLISION", "layer" => nil}} | _] =
             checks(preview, "mm_compile_no_go")

    staged = stage(c, compose(refs))

    assert %{"error" => %{"code" => "checks_failed"}} =
             post_json(
               c,
               "/config/change-sets/#{staged["change_set_id"]}/submit",
               %{"reason" => "Compose catalogs", "expected_version" => staged["version"]},
               422
             )

    id = Compositions.id(c.org.organization_id, c.mission.mission_id, refs)

    assert {:error, :composition_not_found} =
             Compositions.fetch(c.org.organization_id, c.mission.mission_id, id)
  end

  test "read refusals hide foreign IDs and bind cursors to the query parameters", c do
    other = TestFixtures.persist_mission!(TestFixtures.persist_org!())

    foreign =
      import!(
        %{
          c
          | mission: other,
            org: %{organization_id: other.organization_id},
            database: TestFixtures.persist_catalog_database!(other)
        },
        "FOREIGN",
        ["elsewhere"]
      )

    assert read(c, "/catalog/compositions/#{foreign.composition}", 404)["error"]["code"] ==
             "composition_not_found"

    assert read(c, rekey_path(foreign.layer, "/", "/payload"), 404)["error"]["code"] ==
             "layer_not_found"

    assert read(c, "/catalog/layers")["meta"]["total"] == 2
    assert read(c, "/catalog/compositions")["meta"]["total"] == 2

    assert %{"code" => "mount_invalid", "details" => %{"path" => "from"}} =
             read(c, rekey_path(c.bus.layer, "bus", "/payload"), 422)["error"]

    assert %{"code" => "mount_too_deep", "details" => %{"path" => "to"}} =
             read(c, rekey_path(c.bus.layer, "/", "/a/b/c/d/e"), 422)["error"]

    for path <- [
          "/catalog/layers?cursor=bad",
          "/catalog/compositions?cursor=bad",
          rekey_path(c.bus.layer, "/", "/payload") <> "&cursor=bad"
        ] do
      assert read(c, path, 422)["error"]["code"] == "invalid_cursor"
    end
  end

  test "each catalog read keeps its statement count as result sizes grow", c do
    small_composition = stored_composition!(c, [{c.bus.layer, "/bus"}])

    small = [
      "/catalog/layers",
      "/catalog/compositions",
      "/catalog/compositions/#{small_composition}",
      rekey_path(c.bus.layer, "/", "/bus")
    ]

    counts = Enum.map(small, &query_count(c, &1))

    many =
      import!(
        c,
        "LARGE",
        Enum.map(1..105, &"identity_#{String.pad_leading(Integer.to_string(&1), 3, "0")}")
      )

    more = import!(c, "MORE", ["another"])

    composite =
      stored_composition!(c, [
        {c.bus.layer, "/"},
        {c.payload.layer, "/payload"},
        {more.layer, "/more"}
      ])

    larger = [
      "/catalog/layers",
      "/catalog/compositions",
      "/catalog/compositions/#{composite}",
      rekey_path(many.layer, "/", "/bus")
    ]

    assert Enum.map(larger, &query_count(c, &1)) == counts

    rekey = List.last(larger)
    first = read(c, rekey)
    assert length(first["data"]["identities"]) == 100
    cursor = first["meta"]["next_cursor"]
    assert is_binary(cursor)
    next = read(c, rekey <> "&cursor=" <> cursor)
    last = read(c, rekey <> "&cursor=" <> next["meta"]["next_cursor"])
    assert last["meta"]["next_cursor"] == nil
    rows = Enum.flat_map([first, next, last], & &1["data"]["identities"])
    assert length(Enum.uniq(rows)) == first["meta"]["total"]
    assert Enum.map(rows, & &1["from_name"]) == Enum.sort(Enum.map(rows, & &1["from_name"]))

    assert read(c, rekey_path(many.layer, "/", "/elsewhere") <> "&cursor=" <> cursor, 422)[
             "error"
           ]["code"] == "invalid_cursor"
  end

  defp stored_composition!(c, refs) do
    org = c.org.organization_id
    mission = c.mission.mission_id
    actor = %{"actor_kind" => "user", "user_id" => c.admin.user_id}
    {:ok, composition} = Compositions.insert_or_get(org, mission, refs, actor)
    {:ok, _base} = Compositions.effective_revision(org, mission, composition.composition_id, nil)
    composition.composition_id
  end

  defp import!(c, name, fields) do
    items =
      fields
      |> Enum.with_index()
      |> Enum.map_join("", fn {field, index} ->
        """
              - name: #{field}
                data_type: uint
                bit_offset: #{index * 8}
                bit_size: 8
        """
      end)

    apid = name |> String.to_charlist() |> Enum.sum()

    yaml =
      "packets:\n  - name: #{name}\n    apid: #{apid}\n    items:\n" <> items <> "commands: []\n"

    catalog =
      c.database
      |> TestFixtures.start_catalog_revision_import!(revision_label: name, source_artifact: yaml)
      |> TestFixtures.complete_catalog_import_run!()
      |> TestFixtures.fetch_catalog_revision_for_run!()

    {:ok, id} =
      CompositionPins.for_catalog_revision(
        c.org.organization_id,
        c.mission.mission_id,
        catalog.catalog_revision_id
      )

    {:ok, %{imported_layers: [%{layer_id: layer}]}} =
      Compositions.fetch(c.org.organization_id, c.mission.mission_id, id)

    %{layer: layer, catalog: catalog.catalog_revision_id, composition: id}
  end

  defp compose(refs) do
    %{
      "kind" => "mission_model_composition",
      "action" => "create",
      "document" => %{
        "imported_layers" =>
          Enum.map(refs, fn {layer, mount} -> %{"layer_id" => layer, "mount" => mount} end)
      }
    }
  end

  defp preview(c, op), do: post_json(c, "/config/preview", %{"ops" => [op]}, 200)["data"]

  defp stage(c, op),
    do: post_json(c, "/config/stage", %{"summary" => "Composition", "ops" => [op]}, 201)["data"]

  defp assert_field_error(c, op, code, details) do
    assert %{
             "error" => %{
               "code" => "invalid_op",
               "details" => %{
                 "errors" => [%{"path" => "document", "code" => ^code, "details" => ^details}]
               }
             }
           } =
             post_json(c, "/config/preview", %{"ops" => [op]}, 422)
  end

  defp checks(preview, reason),
    do:
      for(check <- preview["checks"], item <- check["items"], item["reason"] == reason, do: item)

  defp rekey_path(layer, from, to),
    do: "/catalog/rekey?" <> URI.encode_query(%{"layer" => layer, "from" => from, "to" => to})

  defp read(c, path, status \\ 200, user \\ nil),
    do:
      (user || c.admin)
      |> TestFixtures.member_conn()
      |> get(c.base <> path)
      |> json_response(status)

  defp post_json(c, path, body, status, user \\ nil),
    do:
      (user || c.admin)
      |> TestFixtures.member_conn()
      |> post(c.base <> path, body)
      |> json_response(status)

  defp query_count(c, path) do
    {_response, queries} = measure(fn -> read(c, path) end)
    length(queries)
  end

  defp measure(fun) do
    ref = make_ref()

    :ok =
      :telemetry.attach(
        ref,
        [:cadence, :repo, :query],
        fn _, _, meta, {owner, ref} ->
          if self() == owner, do: send(owner, {ref, meta.query})
        end,
        {self(), ref}
      )

    try do
      value = fun.()
      {value, collect(ref, [])}
    after
      :telemetry.detach(ref)
    end
  end

  defp collect(ref, acc) do
    receive do
      {^ref, query} -> collect(ref, [query | acc])
    after
      0 -> acc
    end
  end
end
