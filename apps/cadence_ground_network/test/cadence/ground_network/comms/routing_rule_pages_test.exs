defmodule Cadence.GroundNetwork.Comms.RoutingRulePagesTest do
  use Cadence.DataCase, async: true

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.GroundNetwork.Comms.Contracts.{RoutingRule, Transport}
  alias Cadence.GroundNetwork.Comms.{RoutingRuleStore, TransportStore}
  alias Cadence.GroundNetwork.CommsDirectory

  setup do
    suffix = System.unique_integer([:positive])
    org = "org-rule-pages-#{suffix}"
    mission = "mission-rule-pages-#{suffix}"
    persist_mission_scope(org, mission)

    craft =
      for {name, scid} <- [{"Bravo", 12}, {"Alpha", 11}, {"Charlie", 13}], into: %{} do
        {:ok, spacecraft} =
          SpacecraftStore.persist_spacecraft(
            org,
            Spacecraft.new(%{mission_id: mission, display_name: name, scid: scid})
          )

        {name, spacecraft.spacecraft_id}
      end

    {:ok, transport} = TransportStore.persist_transport(org, transport(mission, "Lab TCP"))
    {:ok, other} = TransportStore.persist_transport(org, transport(mission, "Spare TCP"))

    rules =
      for {name, direction, role, via} <- [
            {"Bravo", :inbound, :primary, transport},
            {"Alpha", :inbound, :primary, transport},
            {"Alpha", :inbound, :candidate, transport},
            {"Charlie", :inbound, :primary, transport},
            {"Charlie", :inbound, :primary, other}
          ] do
        label = "#{name} #{role} via #{via.display_name}"

        {:ok, rule} =
          RoutingRuleStore.create_routing_rule(
            org,
            RoutingRule.new(%{
              mission_id: mission,
              spacecraft_id: craft[name],
              display_name: label,
              purpose_label: label,
              direction: direction,
              transport_id: via.transport_id,
              transport_version: via.version,
              role: role
            })
          )

        rule
      end

    %{org: org, mission: mission, craft: craft, transport: transport, other: other, rules: rules}
  end

  test "a page is ordered by spacecraft name, then rule name, with the spacecraft's name", c do
    assert {:ok, page} = CommsDirectory.routing_rules(c.org, c.mission, %{"limit" => "3"})

    assert Enum.map(page.rules, &{&1.spacecraft.name, &1.display_name}) == [
             {"Alpha", "Alpha candidate via Lab TCP"},
             {"Alpha", "Alpha primary via Lab TCP"},
             {"Bravo", "Bravo primary via Lab TCP"}
           ]

    assert page.total == 5
    assert page.next_cursor == "3"

    assert {:ok, last} =
             CommsDirectory.routing_rules(c.org, c.mission, %{
               "limit" => "3",
               "cursor" => page.next_cursor
             })

    assert Enum.map(last.rules, & &1.display_name) == [
             "Charlie primary via Lab TCP",
             "Charlie primary via Spare TCP"
           ]

    assert last.next_cursor == nil
    assert last.total == 5
  end

  test "filters by spacecraft, transport and group; total follows the filter", c do
    assert {:ok, %{total: 3, rules: rules}} =
             CommsDirectory.routing_rules(c.org, c.mission, %{
               "transport_id" => c.transport.transport_id,
               "direction" => "inbound",
               "role" => "primary"
             })

    assert Enum.map(rules, & &1.spacecraft.name) == ["Alpha", "Bravo", "Charlie"]

    assert {:ok, %{total: 2}} =
             CommsDirectory.routing_rules(c.org, c.mission, %{
               "spacecraft_id" => c.craft["Charlie"]
             })

    assert {:ok, %{total: 1, rules: [%{role: :candidate}]}} =
             CommsDirectory.routing_rules(c.org, c.mission, %{"role" => "candidate"})

    assert {:ok, %{total: 0, rules: []}} =
             CommsDirectory.routing_rules(c.org, c.mission, %{"direction" => "outbound"})

    assert {:error, %{role: _message}} =
             CommsDirectory.routing_rules(c.org, c.mission, %{"role" => "boss"})

    assert {:error, %{direction: _message}} =
             CommsDirectory.routing_rules(c.org, c.mission, %{"direction" => "sideways"})
  end

  test "archived rules are not listed or counted", c do
    [first | _rest] = c.rules

    assert {:ok, _archived} =
             RoutingRuleStore.archive_routing_rule(c.org, c.mission, first.routing_rule_id)

    assert {:ok, %{total: 4}} = CommsDirectory.routing_rules(c.org, c.mission, %{})
  end

  test "groups count enabled and distinct spacecraft with one GROUP BY, named by transport", c do
    groups = CommsDirectory.routing_rule_groups(c.org, c.mission)

    assert Enum.map(
             groups,
             &{&1.transport.name, &1.direction, &1.role, &1.enabled_count, &1.disabled_count,
              &1.spacecraft_count}
           ) == [
             {"Lab TCP", "inbound", "candidate", 1, 0, 1},
             {"Lab TCP", "inbound", "primary", 3, 0, 3},
             {"Spare TCP", "inbound", "primary", 1, 0, 1}
           ]
  end

  test "a disabled rule counts as disabled in its group", c do
    [first | _rest] = c.rules

    assert {:ok, _disabled} =
             RoutingRuleStore.update_routing_rule(c.org, c.mission, first.routing_rule_id, %{
               enabled?: false
             })

    assert %{enabled_count: 2, disabled_count: 1, spacecraft_count: 3} =
             c.org
             |> CommsDirectory.routing_rule_groups(c.mission)
             |> Enum.find(&(&1.transport.name == "Lab TCP" and &1.role == "primary"))
  end

  test "transports carry their active rule counts", c do
    counts =
      c.org
      |> CommsDirectory.transports(c.mission)
      |> Map.new(&{&1.display_name, &1.routing_rule_count})

    assert counts == %{"Lab TCP" => 4, "Spare TCP" => 1}
  end

  defp transport(mission, name) do
    Transport.new(%{
      mission_id: mission,
      display_name: name,
      transport_kind: :tcp_socket,
      direction_capability: :inbound,
      adapter_key: :tcp_socket,
      configuration: %{
        "mode" => "listen",
        "expected_peer_addresses" => ["127.0.0.1/32", "::1/128"],
        "direction_capability" => "inbound",
        "host" => "0.0.0.0",
        "port" => "5000",
        "framing_mode" => "raw",
        "tls_enabled" => "false"
      }
    })
  end
end
