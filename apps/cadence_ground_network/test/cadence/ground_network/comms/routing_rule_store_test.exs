defmodule Cadence.GroundNetwork.Comms.RoutingRuleStoreTest do
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.GroundNetwork.Comms.{RoutingRuleStore, TransportStore}
  alias Cadence.GroundNetwork.LinkProfiles

  alias Cadence.Fleet.Spacecraft
  alias Cadence.GroundNetwork.Comms.Contracts.{RoutingRule, Transport}
  alias Cadence.GroundNetwork.LinkProfiles.LinkAssignmentStore

  setup do
    organization_id =
      "org-routing-" <> Integer.to_string(System.unique_integer([:positive]))

    mission_id = "mission-routing-" <> Integer.to_string(System.unique_integer([:positive]))

    persist_mission_scope(organization_id, mission_id)

    spacecraft =
      Spacecraft.new(%{
        mission_id: mission_id,
        display_name: "Alpha",
        scid: 42
      })

    assert {:ok, spacecraft} =
             SpacecraftStore.persist_spacecraft(organization_id, spacecraft)

    transport =
      Transport.new(%{
        mission_id: mission_id,
        display_name: "Lab TCP",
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

    assert {:ok, transport} =
             TransportStore.persist_transport(organization_id, transport)

    %{
      organization_id: organization_id,
      mission_id: mission_id,
      spacecraft: spacecraft,
      transport: transport
    }
  end

  test "creates current state, records events, and materializes runtime compatibility", %{
    organization_id: organization_id,
    mission_id: mission_id,
    spacecraft: spacecraft,
    transport: transport
  } do
    rule =
      RoutingRule.new(%{
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        display_name: "Alpha live telemetry via Lab TCP",
        purpose_label: "Live telemetry",
        direction: :inbound,
        transport_id: transport.transport_id,
        transport_version: transport.version,
        role: :primary
      })

    assert {:ok, persisted} =
             RoutingRuleStore.create_routing_rule(organization_id, rule)

    assert persisted.organization_id == organization_id
    assert persisted.enabled?
    assert persisted.direction == :inbound
    assert is_binary(persisted.materialized_link_assignment_id)

    assert {:ok, assignment} =
             LinkProfiles.fetch_link_assignment(
               organization_id,
               mission_id,
               persisted.materialized_link_assignment_id
             )

    assert assignment.spacecraft_id == spacecraft.spacecraft_id
    assert assignment.direction == :downlink
    assert assignment.selection_role == :selected
    assert assignment.metadata["materialized_from_routing_rule_id"] == persisted.routing_rule_id

    assert [listed] =
             RoutingRuleStore.list_routing_rules(organization_id, mission_id)

    assert listed.routing_rule_id == persisted.routing_rule_id

    assert [created, materialized] =
             RoutingRuleStore.list_routing_rule_events(
               organization_id,
               mission_id,
               persisted.routing_rule_id
             )

    assert created.event_type == :created
    assert materialized.event_type == :materialized
  end

  test "re-saving or archiving a rule retires the paths it materialized before", %{
    organization_id: organization_id,
    mission_id: mission_id,
    spacecraft: spacecraft,
    transport: transport
  } do
    rule =
      RoutingRule.new(%{
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        display_name: "Alpha downlink",
        purpose_label: "TT&C",
        direction: :inbound,
        transport_id: transport.transport_id,
        transport_version: transport.version
      })

    {:ok, first} = RoutingRuleStore.create_routing_rule(organization_id, rule)
    first_assignment = first.materialized_link_assignment_id

    {:ok, second} =
      RoutingRuleStore.update_routing_rule(organization_id, mission_id, first.routing_rule_id, %{
        role: :candidate
      })

    assert second.materialized_link_assignment_id != first_assignment
    assert {:error, _} = LinkAssignmentStore.fetch(organization_id, mission_id, first_assignment)

    assert {:ok, _} =
             LinkAssignmentStore.fetch(
               organization_id,
               mission_id,
               second.materialized_link_assignment_id
             )

    {:ok, _archived} =
      RoutingRuleStore.archive_routing_rule(organization_id, mission_id, first.routing_rule_id)

    assert {:error, _} =
             LinkAssignmentStore.fetch(
               organization_id,
               mission_id,
               second.materialized_link_assignment_id
             )
  end

  test "updates, disables, enables, and archives while recording events", %{
    organization_id: organization_id,
    mission_id: mission_id,
    spacecraft: spacecraft,
    transport: transport
  } do
    rule =
      RoutingRule.new(%{
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        display_name: "Alpha AI&T telemetry",
        purpose_label: "AI&T telemetry",
        direction: :inbound,
        transport_id: transport.transport_id,
        transport_version: transport.version,
        role: :candidate
      })

    assert {:ok, persisted} =
             RoutingRuleStore.create_routing_rule(organization_id, rule)

    assert {:ok, updated} =
             RoutingRuleStore.update_routing_rule(
               organization_id,
               mission_id,
               persisted.routing_rule_id,
               %{purpose_label: "Live telemetry", role: :primary}
             )

    assert updated.purpose_label == "Live telemetry"
    assert updated.role == :primary

    assert {:ok, disabled} =
             RoutingRuleStore.set_routing_rule_enabled(
               organization_id,
               mission_id,
               persisted.routing_rule_id,
               false
             )

    refute disabled.enabled?

    assert {:ok, enabled} =
             RoutingRuleStore.set_routing_rule_enabled(
               organization_id,
               mission_id,
               persisted.routing_rule_id,
               true
             )

    assert enabled.enabled?

    assert {:ok, archived} =
             RoutingRuleStore.archive_routing_rule(
               organization_id,
               mission_id,
               persisted.routing_rule_id,
               %{"reason" => "test"}
             )

    assert archived.lifecycle_state == :archived
    refute archived.enabled?

    assert {:error, :routing_rule_not_found} =
             RoutingRuleStore.fetch_routing_rule(
               organization_id,
               mission_id,
               persisted.routing_rule_id
             )

    event_types =
      RoutingRuleStore.list_routing_rule_events(
        organization_id,
        mission_id,
        persisted.routing_rule_id
      )
      |> Enum.map(& &1.event_type)

    assert :created in event_types
    assert :updated in event_types
    assert :disabled in event_types
    assert :enabled in event_types
    assert :archived in event_types
  end

  test "rejects missing transport references", %{
    organization_id: organization_id,
    mission_id: mission_id,
    spacecraft: spacecraft
  } do
    rule =
      RoutingRule.new(%{
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        display_name: "Missing transport",
        purpose_label: "Live telemetry",
        direction: :inbound,
        transport_id: "transport_missing",
        transport_version: 1,
        role: :primary
      })

    assert {:error, :transport_not_found} =
             RoutingRuleStore.create_routing_rule(organization_id, rule)
  end

  test "the primary uplink rules are the active, enabled, primary, outbound or bidirectional ones",
       %{
         organization_id: organization_id,
         mission_id: mission_id,
         spacecraft: spacecraft,
         transport: transport
       } do
    rule = fn label, direction, role ->
      RoutingRule.new(%{
        mission_id: mission_id,
        spacecraft_id: spacecraft.spacecraft_id,
        display_name: "Alpha #{label}",
        purpose_label: label,
        direction: direction,
        transport_id: transport.transport_id,
        transport_version: transport.version,
        role: role
      })
    end

    create = fn label, direction, role ->
      assert {:ok, persisted} =
               RoutingRuleStore.create_routing_rule(
                 organization_id,
                 rule.(label, direction, role)
               )

      persisted
    end

    create.("a inbound primary", :inbound, :primary)
    create.("b outbound candidate", :outbound, :candidate)
    outbound = create.("c outbound primary", :outbound, :primary)
    both = create.("d bidirectional primary", :bidirectional, :primary)
    off = create.("e outbound primary off", :outbound, :primary)

    assert {:ok, _off} =
             RoutingRuleStore.set_routing_rule_enabled(
               organization_id,
               mission_id,
               off.routing_rule_id,
               false
             )

    ids = [spacecraft.spacecraft_id]

    all =
      organization_id
      |> RoutingRuleStore.list_routing_rules_for_spacecrafts(mission_id, ids)
      |> Map.values()
      |> List.flatten()

    expected =
      all
      |> Enum.filter(fn rule ->
        rule.lifecycle_state == :active and rule.enabled? and rule.role == :primary and
          rule.direction in [:outbound, :bidirectional]
      end)
      |> Enum.map(& &1.routing_rule_id)

    assert expected == [outbound.routing_rule_id, both.routing_rule_id]

    assert organization_id
           |> RoutingRuleStore.list_primary_uplink_rules_for_spacecrafts(mission_id, ids)
           |> Enum.map(& &1.routing_rule_id) == expected

    assert [] ==
             RoutingRuleStore.list_primary_uplink_rules_for_spacecrafts(
               organization_id,
               mission_id,
               [
                 "another-spacecraft"
               ]
             )
  end
end
