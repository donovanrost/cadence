defmodule Cadence.Integration.Configuration.RouteReplanScopeTest do
  @moduledoc """
  QA-15501 (R155): a station or transport change re-plans the routes of the spacecraft whose
  pinned profile version has a rule over that station or transport, and of no other. Found by
  id (the profiles that name them, then the craft pinned to those versions), not by listing the
  fleet.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  import Cadence.ActivationGovernanceFixtures, only: [with_approval_required: 1]

  alias Cadence.Fleet.Configuration
  alias Cadence.GroundNetwork.Comms.RoutingRuleStore

  setup do
    on_exit(with_approval_required(false))
    %{organization_id: org, mission_id: mission} = configuration_mission("replan")
    alice = member_scope(org, :member, "Alice")

    ids = %{
      svb: unique("svb"),
      inu: unique("inu"),
      other: unique("other"),
      svb_tcp: unique("svb-tcp"),
      inu_tcp: unique("inu-tcp"),
      svb_profile: unique("svb-profile"),
      inu_profile: unique("inu-profile")
    }

    ctx = %{org: org, mission: mission, alice: alice, ids: ids}

    apply_ops(ctx, "Two stations, two profiles", [
      create("ground_station", %{"display_name" => "Svalbard", "code" => "SVB"}, ids.svb),
      create("ground_station", %{"display_name" => "Inuvik", "code" => "INU"}, ids.inu),
      create("ground_station", %{"display_name" => "Elsewhere", "code" => "ELS"}, ids.other),
      create("transport", at_station("Svalbard TCP", ids.svb, 5001), ids.svb_tcp),
      create("transport", at_station("Inuvik TCP", ids.inu, 5002), ids.inu_tcp),
      create("spacecraft_profile", profile("Svalbard block", ids.svb), ids.svb_profile),
      create("spacecraft_profile", profile("Inuvik block", ids.inu), ids.inu_profile)
    ])

    [on_svb, on_inu, bare] =
      apply_ops(ctx, "Three spacecraft", [
        create("spacecraft", spacecraft_doc("ON-SVB", 1, {ids.svb_profile, 1})),
        create("spacecraft", spacecraft_doc("ON-INU", 2, {ids.inu_profile, 1})),
        create("spacecraft", spacecraft_doc("BARE", 3))
      ])

    Map.merge(ctx, %{on_svb: on_svb, on_inu: on_inu, bare: bare})
  end

  test "a transport edit at a station re-routes the craft whose profile names it, and only them",
       ctx do
    [svb_before] = routes(ctx, ctx.on_svb)
    [inu_before] = routes(ctx, ctx.on_inu)
    assert svb_before.transport_id == ctx.ids.svb_tcp

    apply_ops(ctx, "Svalbard carries both directions", [
      %{
        kind: "transport",
        action: :update,
        entity_id: ctx.ids.svb_tcp,
        changes: [
          %{path: "configuration.direction_capability", value: "bidirectional"}
        ]
      }
    ])

    assert [svb_after] = routes(ctx, ctx.on_svb)
    assert svb_after.transport_version > svb_before.transport_version
    assert [^inu_before] = routes(ctx, ctx.on_inu)
    assert routes(ctx, ctx.bare) == []
  end

  test "a transport at a station no profile names re-routes nobody", ctx do
    before = Map.new([ctx.on_svb, ctx.on_inu], &{&1, routes(ctx, &1)})

    apply_ops(ctx, "Spare transport", [
      create("transport", at_station("Spare TCP", ctx.ids.other, 5004))
    ])

    assert Map.new([ctx.on_svb, ctx.on_inu], &{&1, routes(ctx, &1)}) == before
    assert routed_entities(ctx) == []
  end

  test "a station change re-routes the craft whose profile names it, and only them", ctx do
    [inu_before] = routes(ctx, ctx.on_inu)

    apply_ops(ctx, "Rename Svalbard", [
      %{
        kind: "ground_station",
        action: :update,
        entity_id: ctx.ids.svb,
        changes: [%{path: "code", value: "SVL"}]
      }
    ])

    assert [%{display_name: "SVL · ON-SVB"}] = routes(ctx, ctx.on_svb)
    assert [^inu_before] = routes(ctx, ctx.on_inu)
    assert routed_entities(ctx) == [ctx.on_svb]
  end

  test "a craft named in the set is re-planned whatever stations the set touches", ctx do
    apply_ops(ctx, "Pin BARE to the Inuvik profile and add a spare transport", [
      %{
        kind: "spacecraft",
        action: :update,
        entity_id: ctx.bare,
        changes: [
          %{path: "spacecraft_type_id", value: ctx.ids.inu_profile},
          %{path: "spacecraft_type_version", value: 1}
        ]
      },
      create("transport", at_station("Spare TCP", ctx.ids.other, 5004))
    ])

    assert [%{transport_id: transport}] = routes(ctx, ctx.bare)
    assert transport == ctx.ids.inu_tcp
    assert routed_entities(ctx) == [ctx.bare]
  end

  defp routes(ctx, spacecraft_id) do
    ctx.org
    |> RoutingRuleStore.list_routing_rules_for_spacecraft(ctx.mission, spacecraft_id)
    |> Enum.filter(&(&1.origin == :profile))
  end

  # The spacecraft whose routes the last applied set re-planned (its ledger's derived entries).
  defp routed_entities(ctx) do
    {:ok, %{head: %{revision: head}}} = Configuration.current(ctx.alice, ctx.mission)
    {:ok, %{entries: entries}} = Configuration.get_revision(ctx.alice, ctx.mission, head)

    entries
    |> Enum.filter(&(&1.kind == "spacecraft_routes"))
    |> Enum.map(& &1.entity_id)
    |> Enum.sort()
  end

  defp at_station(name, station, port) do
    name
    |> transport_doc()
    |> Map.put("ground_station_id", station)
    |> put_in(["configuration", "port"], Integer.to_string(port))
  end

  defp profile(name, station) do
    Map.put(profile_doc(name), "routing_rules", [
      %{
        "id" => "ttc",
        "label" => "TT&C",
        "stations" => [%{"ground_station_id" => station}],
        "legs" => [%{"direction" => "downlink", "role" => "primary"}]
      }
    ])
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
end
