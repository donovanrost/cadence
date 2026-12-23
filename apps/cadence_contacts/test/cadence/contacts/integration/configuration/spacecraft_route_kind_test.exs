defmodule Cadence.Integration.Configuration.SpacecraftRouteKindTest do
  @moduledoc """
  A spacecraft's own extra route (kind `spacecraft_route`, DECISIONS #3 per-spacecraft overrides;
  lead + ux 11-16): one craft, one station outside its profile, its legs; planned like a profile
  route, left alone by profile re-materialization, refused when the profile already gives it.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  import Cadence.ActivationGovernanceFixtures, only: [with_approval_required: 1]

  alias Cadence.Contacts.Schedule.ContactRuntimeConfig
  alias Cadence.Contacts.Schedule.Contracts.ScheduledContact
  alias Cadence.Fleet.ConfigKindSchema
  alias Cadence.Fleet.Configuration
  alias Cadence.GroundNetwork.Comms.ConfigKinds.SpacecraftRoute
  alias Cadence.GroundNetwork.Comms.{RouteMaterializer, RoutingRuleStore}

  setup do
    on_exit(with_approval_required(false))
    %{organization_id: org, mission_id: mission} = configuration_mission("extra-route")
    alice = member_scope(org, :member, "Alice")

    ids = %{
      svb: unique("svb"),
      inu: unique("inu"),
      svb_tcp: unique("svb-tcp"),
      inu_tcp: unique("inu-tcp"),
      profile: unique("block1")
    }

    apply_ops(%{alice: alice, mission: mission}, "Block 1 with Svalbard; Inuvik spare", [
      create("ground_station", %{"display_name" => "Svalbard", "code" => "SVB"}, ids.svb),
      create("ground_station", %{"display_name" => "Inuvik", "code" => "INU"}, ids.inu),
      create("transport", station_transport("Svalbard TCP", ids.svb, "inbound"), ids.svb_tcp),
      create("transport", station_transport("Inuvik TCP", ids.inu, "bidirectional"), ids.inu_tcp),
      create("spacecraft_profile", profile_with_rule(ids.svb), ids.profile)
    ])

    [sc] =
      apply_ops(%{alice: alice, mission: mission}, "First spacecraft", [
        create("spacecraft", spacecraft_doc("EARENDIL-001", 1, {ids.profile, 1}))
      ])

    %{org: org, mission: mission, alice: alice, ids: ids, sc: sc}
  end

  test "an extra route gives one spacecraft a station its profile doesn't", ctx do
    [id] = apply_ops(ctx, "Recovery via Inuvik", [create("spacecraft_route", extra(ctx))])

    assert [down, up] = Enum.sort_by(own_routes(ctx), & &1.leg_direction)
    assert {down.leg_direction, down.direction} == {"downlink", :inbound}
    assert {up.leg_direction, up.direction} == {"uplink", :outbound}

    for route <- [down, up] do
      assert route.origin == :spacecraft
      assert route.profile_rule_id == id
      assert route.transport_id == ctx.ids.inu_tcp
      assert route.display_name == "INU · EARENDIL-001"
      assert route.purpose_label == "Recovery"
    end

    # The profile's own route is untouched.
    assert [%{ground_station_id: svb}] = routes(ctx, :profile)
    assert svb == ctx.ids.svb
  end

  test "editing drops a leg; removing archives the routes", ctx do
    [id] = apply_ops(ctx, "Recovery via Inuvik", [create("spacecraft_route", extra(ctx))])

    apply_ops(ctx, "Downlink only", [
      %{
        kind: "spacecraft_route",
        action: :update,
        entity_id: id,
        changes: [%{path: "uplink", value: "none"}]
      }
    ])

    assert [%{leg_direction: "downlink"}] = own_routes(ctx)

    # The loaded document exposes the same two direction paths the form edits.
    assert %{^id => %{"downlink" => "primary", "uplink" => "none"}} =
             SpacecraftRoute.load(ctx.org, ctx.mission, [id])

    apply_ops(ctx, "Recovered", [%{kind: "spacecraft_route", action: :delete, entity_id: id}])
    assert own_routes(ctx) == []
  end

  test "both route origins follow the transport and pinned assignments remain resolvable", ctx do
    [extra_craft] =
      apply_ops(ctx, "Add a craft without a profile", [
        create("spacecraft", spacecraft_doc("EARENDIL-002", 2))
      ])

    extra = %{
      "spacecraft_id" => extra_craft,
      "ground_station_id" => ctx.ids.svb,
      "transport_id" => ctx.ids.svb_tcp,
      "purpose_label" => "Downlink",
      "downlink" => "primary"
    }

    [keep, remove] =
      apply_ops(ctx, "Two extra routes", [
        create("spacecraft_route", extra),
        create("spacecraft_route", extra)
      ])

    [archived] = RoutingRuleStore.extra_route_rows(ctx.org, ctx.mission, [remove])[remove]

    apply_ops(ctx, "Remove one extra route", [
      %{kind: "spacecraft_route", action: :delete, entity_id: remove}
    ])

    [profile_v1] = routes(ctx, :profile)
    [extra_v1] = RoutingRuleStore.extra_route_rows(ctx.org, ctx.mission, [keep])[keep]

    pinned =
      ScheduledContact.new(%{
        organization_id: ctx.org,
        mission_id: ctx.mission,
        starts_at: ~U[2026-11-28 12:00:00Z],
        ends_at: ~U[2026-11-28 12:10:00Z],
        link_assignment_refs: [
          %{"link_assignment_id" => extra_v1.materialized_link_assignment_id}
        ]
      })

    assert {:ok, paths_v1} = ContactRuntimeConfig.resolve_paths(pinned)

    apply_ops(ctx, "Version shared transport", [
      update("transport", ctx.ids.svb_tcp, "display_name", "Svalbard updated")
    ])

    assert [profile_v2] = routes(ctx, :profile)
    assert [extra_v2] = RoutingRuleStore.extra_route_rows(ctx.org, ctx.mission, [keep])[keep]
    assert {profile_v2.transport_version, extra_v2.transport_version} == {2, 2}
    assert extra_v2.materialized_link_assignment_id != extra_v1.materialized_link_assignment_id

    assert profile_v2.materialized_link_assignment_id !=
             profile_v1.materialized_link_assignment_id

    assert {:ok, ^paths_v1} = ContactRuntimeConfig.resolve_paths(pinned)
    assert {:error, :contact_link_assignment_not_found} = ContactRuntimeConfig.prepare(pinned)

    assert {:ok, %{transport_version: 1, lifecycle_state: :archived}} =
             RoutingRuleStore.fetch_routing_rule_state(
               ctx.org,
               ctx.mission,
               archived.routing_rule_id
             )

    assert {:ok, []} = RouteMaterializer.materialize(ctx.org, ctx.mission, [ctx.sc])
    assert [^profile_v2] = routes(ctx, :profile)
  end

  test "transport preview and apply use the same query counts for 5 and 50 routes", ctx do
    counts =
      for {route_count, scid_base} <- [{5, 10}, {50, 100}] do
        [transport] =
          apply_ops(ctx, "Create target transport", [
            create("transport", station_transport("Target transport", ctx.ids.inu, "inbound"))
          ])

        crafts =
          apply_ops(
            ctx,
            "Add route spacecraft",
            for index <- 1..route_count do
              create(
                "spacecraft",
                spacecraft_doc("Route spacecraft #{scid_base + index}", scid_base + index)
              )
            end
          )

        route_ids =
          apply_ops(
            ctx,
            "Add routes",
            for craft <- crafts do
              create("spacecraft_route", %{
                "spacecraft_id" => craft,
                "ground_station_id" => ctx.ids.inu,
                "transport_id" => transport,
                "purpose_label" => "Downlink",
                "downlink" => "primary"
              })
            end
          )

        ops = [update("transport", transport, "display_name", "Target transport updated")]

        preview_queries =
          count_queries(fn ->
            assert {:ok, %{verdict: :go, effects: [%{route_count: ^route_count}]}} =
                     Configuration.preview(ctx.alice, ctx.mission, {:ops, ops})
          end)

        apply_queries = count_queries(fn -> apply_ops(ctx, "Version target transport", ops) end)

        rows =
          ctx.org
          |> RoutingRuleStore.extra_route_rows(ctx.mission, route_ids)
          |> Map.values()
          |> List.flatten()

        assert length(rows) == route_count
        assert Enum.all?(rows, &(&1.transport_version == 2))
        {preview_queries, apply_queries}
      end

    assert [counts_at_5, counts_at_50] = counts
    assert counts_at_5 == counts_at_50
  end

  # QA-13401 (R136): a run of transport updates repins the routes of every transport in one pass,
  # counts them in one statement, and costs the same statements for 2 transports as for 6.
  test "a run of transport updates repins every transport's routes at constant cost", ctx do
    results =
      for {count, scid_base} <- [{2, 10}, {6, 100}] do
        transport_ops =
          for n <- 1..count do
            create("transport", station_transport("Run #{n}", ctx.ids.inu, "inbound"))
          end

        transports = apply_ops(ctx, "Create #{count} transports", transport_ops)

        craft_ops =
          for n <- 1..count do
            create("spacecraft", spacecraft_doc("Run craft #{scid_base + n}", scid_base + n))
          end

        crafts = apply_ops(ctx, "Add #{count} craft", craft_ops)

        route_ids =
          apply_ops(
            ctx,
            "Add #{count} routes",
            for {craft, transport} <- Enum.zip(crafts, transports) do
              create("spacecraft_route", %{
                "spacecraft_id" => craft,
                "ground_station_id" => ctx.ids.inu,
                "transport_id" => transport,
                "purpose_label" => "Downlink",
                "downlink" => "primary"
              })
            end
          )

        ops = for id <- transports, do: update("transport", id, "display_name", "Renamed #{id}")
        {queries, preview} = preview_cost(ctx, ops)

        assert Enum.map(preview.effects, &{&1.route_count, &1.transport_version}) ==
                 List.duplicate({1, 2}, count)

        apply_ops(ctx, "Version #{count} transports", ops)

        rows =
          ctx.org
          |> RoutingRuleStore.extra_route_rows(ctx.mission, route_ids)
          |> Map.values()
          |> List.flatten()

        assert length(rows) == count
        assert Enum.all?(rows, &(&1.transport_version == 2))
        assert rows |> Enum.map(& &1.transport_id) |> Enum.sort() == Enum.sort(transports)
        queries
      end

    assert [queries, queries] = results
  end

  defp preview_cost(ctx, ops) do
    {queries, preview} =
      count_queries_with(fn ->
        {:ok, %{verdict: :go} = preview} =
          Configuration.preview(ctx.alice, ctx.mission, {:ops, ops})

        preview
      end)

    {queries, preview}
  end

  defp count_queries_with(fun) do
    key = make_ref()

    :ok =
      :telemetry.attach(key, [:cadence, :repo, :query], &__MODULE__.count_query/4, {self(), key})

    try do
      Process.put(key, 0)
      result = fun.()
      {Process.get(key), result}
    after
      :telemetry.detach(key)
      Process.delete(key)
    end
  end

  test "route preview and apply use the same query count for one or 40 two-leg routes", ctx do
    for action <- [:preview, :apply] do
      counts =
        for size <- [1, 40] do
          ops = for _ <- 1..size, do: create("spacecraft_route", extra(ctx))

          count_queries(fn ->
            case action do
              :preview ->
                assert {:ok, %{verdict: :go, diffs: diffs}} =
                         Configuration.preview(ctx.alice, ctx.mission, {:ops, ops})

                assert length(diffs) == size

              :apply ->
                assert length(apply_ops(ctx, "Batch recovery routes", ops)) == size
            end
          end)
        end

      assert [count, count] = counts
      assert count > 0
    end

    assert length(own_routes(ctx)) == 82

    ids = own_routes(ctx) |> Enum.map(& &1.profile_rule_id) |> Enum.uniq()

    counts =
      for size <- [1, 40] do
        ops =
          for id <- Enum.take(ids, size),
              do: update("spacecraft_route", id, "purpose_label", "Operations")

        count_queries(fn ->
          assert {:ok, %{verdict: :go}} =
                   Configuration.preview(ctx.alice, ctx.mission, {:ops, ops})
        end)
      end

    assert [edit_count, edit_count] = counts
  end

  test "a route the profile already gives is refused, in ux's words", ctx do
    doc = %{extra(ctx) | "ground_station_id" => ctx.ids.svb, "uplink" => "none"}

    assert {:ok, %{verdict: :no_go, checks: checks}} =
             Configuration.preview(
               ctx.alice,
               ctx.mission,
               {:ops, [create("spacecraft_route", doc)]}
             )

    assert %{items: [%{errors: [error]}]} = Enum.find(checks, &(&1.key == "validation"))
    assert error.path == "ground_station_id"
    assert error.message == "EARENDIL-001 already has this route from its profile."
  end

  test "batch planning reports the same field errors as single route validation", ctx do
    [other] =
      apply_ops(ctx, "Second spacecraft", [
        create("spacecraft", spacecraft_doc("EARENDIL-002", 2, {ctx.ids.profile, 1}))
      ])

    [route_id] = apply_ops(ctx, "Recovery via Inuvik", [create("spacecraft_route", extra(ctx))])
    current = Map.fetch!(SpacecraftRoute.load(ctx.org, ctx.mission, [route_id]), route_id)

    transitions = [
      %{
        action: :create,
        id: unique("covered-by-profile"),
        current: nil,
        proposed: %{extra(ctx) | "ground_station_id" => ctx.ids.svb, "uplink" => "none"}
      },
      %{
        action: :create,
        id: unique("missing-transport"),
        current: nil,
        proposed: Map.put(extra(ctx), "transport_id", "missing-transport")
      },
      %{
        action: :update,
        id: route_id,
        current: current,
        proposed: %{current | "spacecraft_id" => other}
      }
    ]

    expected =
      for %{action: action, id: id, current: current, proposed: proposed} <- transitions do
        assert {:error, fields} =
                 SpacecraftRoute.validate(ctx.org, ctx.mission, action, id, current, proposed)

        {:invalid, fields}
      end

    {_, rows} = SpacecraftRoute.load_batch(ctx.org, ctx.mission, Enum.map(transitions, & &1.id))
    assert {:ok, ^expected} = SpacecraftRoute.write_batch(ctx.org, ctx.mission, transitions, rows)
  end

  test "a leg the station's transport can't carry is refused", ctx do
    # Svalbard's only transport is inbound: no uplink leg there.
    doc = %{extra(ctx) | "ground_station_id" => ctx.ids.svb, "downlink" => "none"}

    assert {:ok, %{verdict: :no_go, checks: checks}} =
             Configuration.preview(
               ctx.alice,
               ctx.mission,
               {:ops, [create("spacecraft_route", doc)]}
             )

    assert %{items: [%{errors: [%{path: "ground_station_id"}]}]} =
             Enum.find(checks, &(&1.key == "validation"))
  end

  test "both directions none is refused on downlink, before anything stages", ctx do
    doc = %{extra(ctx) | "downlink" => "none", "uplink" => "none"}

    assert {:error, {:invalid_op, 0, [%{path: "downlink", message: message}]}} =
             Configuration.preview(
               ctx.alice,
               ctx.mission,
               {:ops, [create("spacecraft_route", doc)]}
             )

    assert message == "Choose a role for downlink, uplink or both"
  end

  test "transport choice errors are on transport_id, in ux's words", ctx do
    # A transport at another station.
    elsewhere = Map.put(extra(ctx), "transport_id", ctx.ids.svb_tcp)
    assert [%{path: "transport_id", message: m1}] = validation_errors(ctx, elsewhere)
    assert m1 == "Svalbard TCP isn't at Inuvik"

    # Two transports at the station that can carry a leg, and none named.
    apply_ops(ctx, "A second Inuvik transport", [
      create("transport", station_transport("Inuvik spare", ctx.ids.inu, "bidirectional"))
    ])

    assert [%{path: "transport_id", message: m2} | _] = validation_errors(ctx, extra(ctx))
    assert m2 == "Inuvik has 2 transports that can carry downlink; choose one"

    # Naming one resolves it.
    named = Map.put(extra(ctx), "transport_id", ctx.ids.inu_tcp)
    assert validation_errors(ctx, named) == []
  end

  test "the form schema: required directions with ux's defaults; stations and transports listed",
       ctx do
    assert {:ok, fields} = ConfigKindSchema.fields("spacecraft_route", ctx.org, ctx.mission)
    by_path = Map.new(fields, &{&1.path, &1})

    assert Enum.map(fields, & &1.path) ==
             ~w(spacecraft_id ground_station_id transport_id downlink uplink display_name purpose_label)

    assert %{required: true, default: "primary"} = by_path["downlink"]
    assert %{required: true, default: "none"} = by_path["uplink"]
    assert %{value: "none", label: "Not used"} in by_path["uplink"].enum
    assert by_path["spacecraft_id"].create_only
    assert %{value: ctx.ids.inu, label: "Inuvik · INU"} in by_path["ground_station_id"].enum
    assert %{value: ctx.ids.inu_tcp, label: "Inuvik TCP · Inuvik"} in by_path["transport_id"].enum
  end

  test "profile re-materialization leaves the extra route alone", ctx do
    apply_ops(ctx, "Recovery via Inuvik", [create("spacecraft_route", extra(ctx))])

    # Excluding Svalbard re-materializes the craft's profile routes (none left)...
    apply_ops(ctx, "No Svalbard", [
      %{
        kind: "spacecraft_override",
        action: :update,
        entity_id: ctx.sc,
        changes: [
          %{
            path: "routing/ttc/excluded_stations",
            value: %{"value" => [ctx.ids.svb], "reason" => "Antenna down"}
          }
        ]
      }
    ])

    assert routes(ctx, :profile) == []
    # ... and the extra route is still there.
    assert length(own_routes(ctx)) == 2
  end

  # The route as WRITTEN is the source; the rows are its resolved output (lead, fe-setup's catch).
  # load/3 returns exactly what was staged, so the console's Edit gets it back.
  describe "round trip: load(stage(doc)) == doc" do
    test "an empty transport stays empty (the station's transport per leg)", ctx do
      doc = extra(ctx)
      [id] = apply_ops(ctx, "Recovery via Inuvik", [create("spacecraft_route", doc)])

      assert Enum.all?(own_routes(ctx), &(&1.transport_id == ctx.ids.inu_tcp))
      assert SpacecraftRoute.load(ctx.org, ctx.mission, [id]) == %{id => doc}
    end

    test "two legs on two different station transports stay unpinned, and an edit keeps it so",
         ctx do
      kir = unique("kir")

      apply_ops(ctx, "Kiruna", [
        create("ground_station", %{"display_name" => "Kiruna", "code" => "KIR"}, kir),
        create("transport", station_transport("Kiruna down", kir, "inbound"), unique("kir-down")),
        create("transport", station_transport("Kiruna up", kir, "outbound"), unique("kir-up"))
      ])

      doc = %{extra(ctx) | "ground_station_id" => kir}
      [id] = apply_ops(ctx, "Via Kiruna", [create("spacecraft_route", doc)])

      assert own_routes(ctx) |> Enum.map(& &1.transport_id) |> Enum.uniq() |> length() == 2
      assert SpacecraftRoute.load(ctx.org, ctx.mission, [id]) == %{id => doc}

      apply_ops(ctx, "Relabel", [update("spacecraft_route", id, "purpose_label", "Test")])

      assert SpacecraftRoute.load(ctx.org, ctx.mission, [id]) == %{
               id => %{doc | "purpose_label" => "Test"}
             }
    end

    test "a name template stays a template; the rows carry it rendered", ctx do
      doc = Map.put(extra(ctx), "display_name", "Spare {station} for {spacecraft}")
      [id] = apply_ops(ctx, "Named", [create("spacecraft_route", doc)])

      assert Enum.all?(own_routes(ctx), &(&1.display_name == "Spare INU for EARENDIL-001"))
      assert SpacecraftRoute.load(ctx.org, ctx.mission, [id]) == %{id => doc}
    end

    test "an edit that resolves to the same rows still stores what was written", ctx do
      [id] = apply_ops(ctx, "Recovery via Inuvik", [create("spacecraft_route", extra(ctx))])
      before = own_routes(ctx) |> Enum.map(&{&1.routing_rule_id, &1.transport_id}) |> Enum.sort()

      # Pinning the transport the station resolves to anyway: same rows, a different document.
      apply_ops(ctx, "Pin", [update("spacecraft_route", id, "transport_id", ctx.ids.inu_tcp)])

      assert own_routes(ctx) |> Enum.map(&{&1.routing_rule_id, &1.transport_id}) |> Enum.sort() ==
               before

      assert %{^id => %{"transport_id" => pinned}} =
               SpacecraftRoute.load(ctx.org, ctx.mission, [id])

      assert pinned == ctx.ids.inu_tcp
    end
  end

  defp extra(ctx),
    do: %{
      "spacecraft_id" => ctx.sc,
      "ground_station_id" => ctx.ids.inu,
      "purpose_label" => "Recovery",
      "downlink" => "primary",
      "uplink" => "primary"
    }

  defp downlink, do: %{"direction" => "downlink", "role" => "primary"}

  defp validation_errors(ctx, doc) do
    {:ok, %{checks: checks}} =
      Configuration.preview(ctx.alice, ctx.mission, {:ops, [create("spacecraft_route", doc)]})

    case Enum.find(checks, &(&1.key == "validation")) do
      %{items: [%{errors: errors}]} -> errors
      _clean -> []
    end
  end

  defp station_transport(name, station, direction) do
    name
    |> transport_doc()
    |> put_in(["configuration", "direction_capability"], direction)
    |> Map.put("ground_station_id", station)
  end

  defp profile_with_rule(station),
    do:
      Map.put(profile_doc("Block 1"), "routing_rules", [
        %{
          "id" => "ttc",
          "label" => "TT&C",
          "stations" => [%{"ground_station_id" => station}],
          "legs" => [downlink()]
        }
      ])

  defp routes(ctx, origin),
    do:
      ctx.org
      |> RoutingRuleStore.list_routing_rules_for_spacecraft(ctx.mission, ctx.sc)
      |> Enum.filter(&(&1.origin == origin))

  defp own_routes(ctx), do: routes(ctx, :spacecraft)

  defp count_queries(fun) do
    key = make_ref()

    :ok =
      :telemetry.attach(key, [:cadence, :repo, :query], &__MODULE__.count_query/4, {self(), key})

    try do
      Process.put(key, 0)
      fun.()
      Process.get(key)
    after
      :telemetry.detach(key)
      Process.delete(key)
    end
  end

  @doc false
  def count_query(_event, _measurements, _metadata, {owner, key}) do
    if self() == owner, do: Process.put(key, Process.get(key) + 1)
  end

  defp apply_ops(%{alice: alice, mission: mission}, summary, ops) do
    {:ok, staged} = Configuration.stage(alice, mission, %{summary: summary}, ops)

    {:ok, %{state: :applied}} =
      Configuration.submit(alice, mission, staged.change_set_id, %{
        reason: "Test change: " <> summary,
        expected_version: staged.version
      })

    staged.entity_ids
  end

  defp create(kind, document, id \\ nil) do
    op = %{kind: kind, action: :create, document: document}
    if id, do: Map.put(op, :entity_id, id), else: op
  end

  defp update(kind, id, path, value),
    do: %{kind: kind, action: :update, entity_id: id, changes: [%{path: path, value: value}]}
end
