defmodule Cadence.Telemetry.Storage.Runtime.Handlers.DefinitionBoundTelemetryHandler do
  @moduledoc """
  Telemetry application handler backed by a governed packet definition.
  """

  @behaviour Cadence.MissionRuntime.Dispatch.Handler
  @behaviour Cadence.MissionRuntime.Capabilities.Family

  alias Cadence.Capability.Definitions.DefinitionBoundTelemetry, as: Definition
  alias Cadence.MissionRuntime.Dispatch.Contracts.WorkItem
  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.MissionRuntime.Protocol.Contracts.{Origin, PacketRecord}
  alias Cadence.Platform.ContentHash
  alias Cadence.Telemetry.PacketDefinition
  alias Cadence.Telemetry.Storage.Extractor

  @impl true
  defdelegate descriptor(), to: Definition

  @impl true
  def handler_key, do: :definition_bound_telemetry

  @impl true
  defdelegate validate_config(configuration, validation_context), to: Definition

  @impl true
  def build_instance(%PacketDefinition{} = packet_definition, _activation_context),
    do: {:ok, packet_definition}

  def build_instance(nil, _activation_context), do: {:error, :missing_packet_definition}

  def build_instance(configuration, _activation_context),
    do: {:error, {:unsupported_handler_configuration, configuration}}

  @impl true
  def handle(%PacketRecord{} = packet_record, %WorkItem{} = work_item) do
    with %PacketDefinition{} = packet_definition <- work_item.handler_configuration,
         :ok <- validate_mission(packet_record, packet_definition),
         :ok <- validate_apid(packet_record, packet_definition),
         {:ok, extracted_fields} <-
           Extractor.extract(packet_record.packet_data, packet_definition) do
      {:ok,
       Enum.map(extracted_fields, &to_sample(&1, packet_record, packet_definition, work_item))}
    else
      nil -> {:error, :missing_packet_definition}
      {:error, reason} -> {:error, reason}
    end
  end

  defp validate_apid(%PacketRecord{apid: apid}, %PacketDefinition{apid: apid}), do: :ok

  defp validate_apid(%PacketRecord{apid: packet_apid}, %PacketDefinition{apid: definition_apid}) do
    {:error, {:apid_mismatch, packet_apid, definition_apid}}
  end

  defp validate_mission(%PacketRecord{mission_id: mission_id}, %PacketDefinition{
         mission_id: mission_id
       }),
       do: :ok

  defp validate_mission(
         %PacketRecord{mission_id: packet_mission_id},
         %PacketDefinition{mission_id: definition_mission_id}
       ) do
    {:error, {:mission_mismatch, packet_mission_id, definition_mission_id}}
  end

  defp to_sample({field_definition, raw_value}, packet_record, packet_definition, work_item) do
    point_name = packet_definition.packet_name <> "." <> field_definition.name

    %Sample{
      # #161: the packet's id, never the evidence's. A journaled packet's id is its journal
      # position (#71), so a replay that batches the journal differently re-derives the same
      # sample ids; a packet without one keeps its evidence-scoped id, one sample per receipt.
      sample_id:
        "sample_" <>
          ContentHash.term_sha256({
            packet_record.packet_id,
            packet_definition.packet_definition_id,
            field_definition.field_id,
            raw_value
          }),
      mission_id: packet_record.mission_id,
      spacecraft_id: packet_record.spacecraft_id,
      point_id: point_name,
      point_name: point_name,
      semantic_id: field_definition.parameter_id,
      qualified_name: field_definition.qualified_name,
      producer_kind: :container,
      producer_id: packet_definition.packet_definition_id,
      packet_definition_id: packet_definition.packet_definition_id,
      packet_definition_version: packet_definition.version,
      packet_id: packet_record.packet_id,
      evidence_id: packet_record.evidence_id,
      raw_value: raw_value,
      engineering_value: raw_value,
      quality_state: :good,
      generation_time: packet_record.source_time,
      receipt_time: packet_record.receipt_time,
      generation_time_source: generation_time_source(packet_record),
      frame_ref: frame_ref(packet_record),
      journal_frame: packet_record.journal_frame,
      origin: Origin.from_packet(packet_record),
      provenance: %{
        evidence_id: packet_record.evidence_id,
        packet_id: packet_record.packet_id,
        binding_rule_id: work_item.binding_rule_id,
        semantic_id: field_definition.parameter_id,
        qualified_name: field_definition.qualified_name,
        producer_kind: :container,
        producer_id: packet_definition.packet_definition_id
      }
    }
  end

  # Identity v2: a CCSDS packet is told apart by its source sequence count, with or without
  # on-board time. Count-less packets would need a stream position; no producer has one today.
  defp frame_ref(%PacketRecord{apid: apid, sequence_count: count})
       when is_integer(apid) and is_integer(count),
       do: {:seq, apid, count}

  defp frame_ref(%PacketRecord{}), do: nil

  defp generation_time_source(%PacketRecord{provenance: provenance}) when is_map(provenance) do
    case Map.get(
           provenance,
           :generation_time_source,
           Map.get(provenance, "generation_time_source")
         ) do
      source when source in [:receipt, "receipt"] -> :receipt
      source when source in [:onboard, "onboard"] -> :onboard
      _unknown -> nil
    end
  end

  defp generation_time_source(%PacketRecord{}), do: nil
end
