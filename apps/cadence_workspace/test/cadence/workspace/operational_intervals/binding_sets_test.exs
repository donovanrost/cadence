defmodule Cadence.Workspace.OperationalIntervals.BindingSetsTest do
  use Cadence.DataCase, async: true

  import Cadence.OperationalEventsFixtures

  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.Governance
  alias Cadence.MissionRuntime.Engine.Contracts.MissionRuntimeSpec
  alias Cadence.Workspace.OperationalIntervals.BindingSets

  @event_bus __MODULE__.EventBus

  setup do
    organization_id =
      "org-operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    mission_id =
      "operational-events-" <> Integer.to_string(System.unique_integer([:positive]))

    persist_mission_scope(organization_id, mission_id)

    %{organization_id: organization_id, mission_id: mission_id}
  end

  test "projects binding-set activation intervals from operational events", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    first_activated_at = DateTime.from_unix!(1_700_060_100, :second)
    second_activated_at = DateTime.from_unix!(1_700_060_200, :second)

    first_binding_set = telemetry_binding_set(mission_id, "runtime-basis-a", 42)
    second_binding_set = telemetry_binding_set(mission_id, "runtime-basis-b", 43)

    assert {:ok, _binding_set} =
             Governance.persist_binding_set(organization_id, first_binding_set)

    assert {:ok, _binding_set} =
             Governance.persist_binding_set(organization_id, second_binding_set)

    assert {:ok, _activation} =
             record_binding_set_activation(
               organization_id,
               mission_id,
               first_binding_set.binding_set_id,
               first_binding_set.version,
               activated_at: first_activated_at
             )

    assert {:ok, _activation} =
             record_binding_set_activation(
               organization_id,
               mission_id,
               second_binding_set.binding_set_id,
               second_binding_set.version,
               activated_at: second_activated_at
             )

    [first_interval, second_interval] =
      BindingSets.binding_set_intervals(organization_id, mission_id, order: :asc)

    assert first_interval.kind == :binding_set
    assert first_interval.subject_kind == :binding_set
    assert first_interval.subject_id == first_binding_set.binding_set_id
    assert DateTime.compare(first_interval.starts_at, first_activated_at) == :eq
    assert DateTime.compare(first_interval.ends_at, second_activated_at) == :eq
    assert first_interval.superseded_by_event_id == second_interval.source_event_id
    assert first_interval.payload["binding_set_id"] == first_binding_set.binding_set_id

    assert second_interval.subject_id == second_binding_set.binding_set_id
    assert DateTime.compare(second_interval.starts_at, second_activated_at) == :eq
    assert is_nil(second_interval.ends_at)
    assert is_nil(second_interval.superseded_by_event_id)

    [active_before_second] =
      BindingSets.binding_set_intervals(
        organization_id,
        mission_id,
        at: DateTime.from_unix!(1_700_060_150, :second)
      )

    assert active_before_second.subject_id == first_binding_set.binding_set_id

    [active_after_second] =
      BindingSets.binding_set_intervals(
        organization_id,
        mission_id,
        at: DateTime.from_unix!(1_700_060_250, :second)
      )

    assert active_after_second.subject_id == second_binding_set.binding_set_id

    assert [^first_interval] =
             BindingSets.binding_set_intervals(
               organization_id,
               mission_id,
               binding_set_id: first_binding_set.binding_set_id
             )
  end

  test "projects application binding intervals from active binding-set intervals", %{
    organization_id: organization_id,
    mission_id: mission_id
  } do
    first_activated_at = ~U[2026-06-21 20:00:00Z]
    second_activated_at = ~U[2026-06-21 21:00:00Z]

    persist_source_endpoint_scope(organization_id, mission_id, "endpoint-sc-001")

    first_binding_set =
      application_binding_set(mission_id, "runtime-apps-a",
        source_endpoint_ref: "endpoint-sc-001",
        apid: 42,
        metric_name: "packets_v1"
      )

    second_binding_set =
      application_binding_set(mission_id, "runtime-apps-b",
        source_endpoint_ref: "endpoint-sc-001",
        apid: 43,
        metric_name: "packets_v2"
      )

    assert {:ok, _binding_set} =
             Governance.persist_binding_set(organization_id, first_binding_set)

    assert {:ok, _binding_set} =
             Governance.persist_binding_set(organization_id, second_binding_set)

    assert {:ok, _activation} =
             record_binding_set_activation(
               organization_id,
               mission_id,
               first_binding_set.binding_set_id,
               first_binding_set.version,
               activated_at: first_activated_at
             )

    assert {:ok, _activation} =
             record_binding_set_activation(
               organization_id,
               mission_id,
               second_binding_set.binding_set_id,
               second_binding_set.version,
               activated_at: second_activated_at
             )

    [first_interval, second_interval] =
      BindingSets.application_binding_intervals(organization_id, mission_id,
        source_endpoint_ref: "endpoint-sc-001",
        application_key: :packet_counter,
        order: :asc
      )

    assert first_interval.kind == :application_binding
    assert first_interval.subject_kind == :application_binding
    assert first_interval.subject_id == "runtime-apps-a-packet-counter-rule"
    assert DateTime.compare(first_interval.starts_at, first_activated_at) == :eq
    assert DateTime.compare(first_interval.ends_at, second_activated_at) == :eq
    assert first_interval.superseded_by_event_id == second_interval.source_event_id
    assert first_interval.payload["binding_set_id"] == "runtime-apps-a"
    assert first_interval.payload["binding_set_version"] == 1
    assert first_interval.payload["binding_rule_id"] == "runtime-apps-a-packet-counter-rule"
    assert first_interval.payload["capability_instance_id"] == "runtime-apps-a-packet-counter"
    assert first_interval.payload["application_key"] == :packet_counter
    assert first_interval.payload["target_scope"] == :source_endpoint
    assert first_interval.payload["source_endpoint_ref"] == "endpoint-sc-001"
    assert first_interval.payload["packet_kind"] == :space_packet
    assert first_interval.payload["apid"] == 42
    assert first_interval.payload["fanout_mode"] == :multi
    assert first_interval.payload["capability_lifecycle_state"] == :active

    assert first_interval.metadata["binding_set_interval_id"] =~
             "effective_interval:binding_set:"

    assert second_interval.subject_id == "runtime-apps-b-packet-counter-rule"
    assert DateTime.compare(second_interval.starts_at, second_activated_at) == :eq
    assert second_interval.ends_at == nil
    assert second_interval.payload["binding_set_id"] == "runtime-apps-b"
    assert second_interval.payload["apid"] == 43

    [active_before_second] =
      BindingSets.application_binding_intervals(organization_id, mission_id,
        at: ~U[2026-06-21 20:30:00Z],
        target_scope: :source_endpoint
      )

    assert active_before_second.payload["binding_set_id"] == "runtime-apps-a"

    [active_after_second] =
      BindingSets.application_binding_intervals(organization_id, mission_id,
        at: ~U[2026-06-21 21:30:00Z],
        capability_instance_id: "runtime-apps-b-packet-counter"
      )

    assert active_after_second.payload["binding_set_id"] == "runtime-apps-b"
  end

  defp record_binding_set_activation(
         organization_id,
         mission_id,
         binding_set_id,
         version,
         opts
       ) do
    with {:ok, binding_set} <-
           Governance.fetch_binding_set(
             organization_id,
             mission_id,
             binding_set_id,
             version
           ) do
      ActivationGenerations.record_binding_set_activation(
        organization_id,
        mission_id,
        binding_set_id,
        version,
        opts
        |> Keyword.put(
          :binding_set_content_sha256,
          MissionRuntimeSpec.content_sha256(binding_set)
        )
        |> Keyword.put_new(:event_bus, @event_bus)
      )
    end
  end
end
