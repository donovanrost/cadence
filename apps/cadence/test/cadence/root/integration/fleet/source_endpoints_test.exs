# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.Fleet.SourceEndpointsTest do
  use Cadence.RuntimeCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.Capability.Dispatch.{BindingRule, BindingSet}
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.Telemetry.PacketDefinition

  @organization_id "org-alpha"
  @mission_id "mission-alpha"

  test "resolves ingress evidence to a mission-owned source endpoint by source_ref" do
    persist_mission_scope(@organization_id, @mission_id)

    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: "sc-001",
        organization_id: @organization_id,
        mission_id: @mission_id,
        display_name: "SC-001"
      })

    assert {:ok, _persisted_spacecraft} =
             SpacecraftStore.persist_spacecraft(@organization_id, spacecraft)

    assert {:ok, persisted_source_endpoint} =
             SourceEndpoints.create_source_endpoint(@organization_id, @mission_id, %{
               spacecraft_id: "sc-001",
               source_ref: "provider/path-a",
               display_name: "SC-001 Downlink"
             })

    raw_evidence =
      RawEvidence.new(%{
        mission_id: @mission_id,
        source_ref: "provider/path-a",
        raw: build_space_packet(42, 7, <<0, 10>>)
      })

    assert {:ok, result} =
             Cadence.IngressTestSupport.process_telemetry_ingress_under(
               raw_evidence,
               telemetry_binding_set(@organization_id, @mission_id)
             )

    assert result.raw_evidence.source_endpoint_ref == persisted_source_endpoint.source_endpoint_id
    assert result.raw_evidence.spacecraft_id == "sc-001"

    [packet_record] = result.packet_records

    assert packet_record.source_endpoint_ref ==
             persisted_source_endpoint.source_endpoint_id

    assert packet_record.spacecraft_id == "sc-001"
  end

  test "lists source endpoints filtered by spacecraft scope" do
    persist_mission_scope(@organization_id, @mission_id)

    spacecraft_alpha =
      Spacecraft.new(%{
        spacecraft_id: "sc-001",
        organization_id: @organization_id,
        mission_id: @mission_id,
        display_name: "SC-001"
      })

    spacecraft_beta =
      Spacecraft.new(%{
        spacecraft_id: "sc-002",
        organization_id: @organization_id,
        mission_id: @mission_id,
        display_name: "SC-002"
      })

    assert {:ok, _persisted_spacecraft} =
             SpacecraftStore.persist_spacecraft(@organization_id, spacecraft_alpha)

    assert {:ok, _persisted_spacecraft} =
             SpacecraftStore.persist_spacecraft(@organization_id, spacecraft_beta)

    assert {:ok, endpoint_alpha} =
             SourceEndpoints.create_source_endpoint(@organization_id, @mission_id, %{
               spacecraft_id: "sc-001",
               source_ref: "provider/path-a"
             })

    assert {:ok, _endpoint_beta} =
             SourceEndpoints.create_source_endpoint(@organization_id, @mission_id, %{
               spacecraft_id: "sc-002",
               source_ref: "provider/path-a"
             })

    filtered_source_endpoints =
      SourceEndpoints.list_source_endpoints(@organization_id, @mission_id,
        spacecraft_id: "sc-001"
      )

    assert Enum.map(filtered_source_endpoints, & &1.source_endpoint_id) == [
             endpoint_alpha.source_endpoint_id
           ]

    assert Enum.map(filtered_source_endpoints, & &1.spacecraft_id) == ["sc-001"]
  end

  test "resolves TM transfer-frame evidence to a source endpoint by SCID" do
    persist_mission_scope(@organization_id, @mission_id)

    spacecraft =
      Spacecraft.new(%{
        spacecraft_id: "sc-042",
        organization_id: @organization_id,
        mission_id: @mission_id,
        display_name: "SC-042",
        scid: 42
      })

    assert {:ok, _persisted_spacecraft} =
             SpacecraftStore.persist_spacecraft(@organization_id, spacecraft)

    assert {:ok, persisted_source_endpoint} =
             SourceEndpoints.create_source_endpoint(@organization_id, @mission_id, %{
               spacecraft_id: "sc-042",
               scid: 42,
               display_name: "SC-042 Downlink"
             })

    raw_evidence =
      RawEvidence.new(%{
        mission_id: @mission_id,
        protocol_family: :tm_transfer_frame,
        direction: :downlink,
        raw: tm_frame_header(42)
      })

    assert {:ok, resolved_evidence} = SourceEndpoints.resolve_raw_evidence(raw_evidence)
    assert resolved_evidence.source_endpoint_ref == persisted_source_endpoint.source_endpoint_id
    assert resolved_evidence.spacecraft_id == "sc-042"
  end

  test "a repeated natural identity returns the stored row and is scoped to its mission" do
    persist_mission_scope(@organization_id, @mission_id)
    persist_mission_scope("org-beta", "mission-beta")

    attrs = %{source_ref: "provider/shared", display_name: "original"}

    assert {:ok, original} =
             SourceEndpoints.create_source_endpoint(@organization_id, @mission_id, attrs)

    assert {:ok, ^original} =
             SourceEndpoints.create_source_endpoint(@organization_id, @mission_id, %{
               attrs
               | display_name: "changed during retry"
             })

    assert {:ok, other} =
             SourceEndpoints.create_source_endpoint("org-beta", "mission-beta", attrs)

    assert other.source_endpoint_id != original.source_endpoint_id

    assert {:error, :source_endpoint_not_found} =
             SourceEndpoints.fetch_source_endpoint(
               @organization_id,
               @mission_id,
               other.source_endpoint_id
             )

    for id <- [other.source_endpoint_id, "unknown-endpoint"] do
      assert {:error, :source_endpoint_id_server_generated} =
               SourceEndpoints.create_source_endpoint(
                 @organization_id,
                 @mission_id,
                 Map.put(attrs, :source_endpoint_id, id)
               )
    end
  end

  test "blank source references create independent endpoints" do
    persist_mission_scope(@organization_id, @mission_id)

    assert {:ok, first} =
             SourceEndpoints.create_source_endpoint(@organization_id, @mission_id, %{
               source_ref: " "
             })

    assert {:ok, second} =
             SourceEndpoints.create_source_endpoint(@organization_id, @mission_id, %{})

    assert first.source_ref == nil
    assert first.source_endpoint_id != second.source_endpoint_id
  end

  defp telemetry_binding_set(organization_id, mission_id) do
    packet_definition =
      PacketDefinition.new(%{
        organization_id: organization_id,
        mission_id: mission_id,
        packet_definition_id: "hk",
        packet_name: "HK",
        apid: 42,
        version: 1,
        fields: [
          %{field_id: "counter", name: "counter", offset_bits: 0, size_bits: 16, data_type: :uint}
        ]
      })

    BindingSet.new(%{
      organization_id: organization_id,
      mission_id: mission_id,
      binding_set_id: "source-endpoint-test",
      version: 1,
      rules: [
        BindingRule.new(%{
          binding_rule_id: "hk-rule",
          handler_key: :definition_bound_telemetry,
          packet_kind: :space_packet,
          apid: 42,
          handler_configuration: packet_definition
        })
      ]
    })
  end

  defp build_space_packet(apid, sequence_count, packet_data) do
    packet_length = byte_size(packet_data) - 1

    <<
      0::3,
      0::1,
      0::1,
      apid::11,
      3::2,
      sequence_count::14,
      packet_length::16,
      packet_data::binary
    >>
  end

  defp tm_frame_header(scid) do
    <<
      0::2,
      scid::10,
      0::20
    >>
  end
end
