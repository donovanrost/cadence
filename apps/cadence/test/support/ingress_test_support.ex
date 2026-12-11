defmodule Cadence.IngressTestSupport do
  @moduledoc false
  # Test-only composition of the ingress steps the removed `Cadence` facade used to bundle:
  # resolve the raw evidence, process it (through the runtime, or through a binding set's
  # dispatcher), and optionally persist the result.

  alias Cadence.ApplicationDispatch.BindingSet
  alias Cadence.ApplicationDispatch.DispatchDecision
  alias Cadence.ApplicationDispatch.Dispatcher
  alias Cadence.Governance
  alias Cadence.Ingress.RawEvidence
  alias Cadence.Protocol.{PacketRecord, TMFrameIngress}
  alias Cadence.Protocol.SpacePacketDecoder
  alias Cadence.Runtime
  alias Cadence.Runtime.Persistence
  alias Cadence.SourceEndpoints
  alias Cadence.Telemetry.Profiler, as: TelemetryProfiler

  @spec process_telemetry_ingress(RawEvidence.t(), BindingSet.t()) ::
          {:ok, map()} | {:error, term()}
  def process_telemetry_ingress(%RawEvidence{} = raw_evidence, %BindingSet{} = binding_set) do
    with {:ok, %RawEvidence{} = resolved_raw_evidence} <- resolve_raw_evidence(raw_evidence),
         :ok <- validate_binding_set_mission(resolved_raw_evidence, binding_set),
         {:ok, decode_result} <- decode_raw_evidence_packets(resolved_raw_evidence),
         {:ok, dispatch_result} <- execute_dispatches(decode_result, binding_set) do
      {:ok, build_processing_result(resolved_raw_evidence, dispatch_result)}
    end
  end

  @spec process_telemetry_ingress(RawEvidence.t(), binary()) ::
          {:ok, map()} | {:error, term()}
  def process_telemetry_ingress(%RawEvidence{} = raw_evidence, binding_set_id)
      when is_binary(binding_set_id) do
    with {:ok, %BindingSet{} = binding_set} <-
           Governance.fetch_latest_binding_set(raw_evidence.mission_id, binding_set_id) do
      process_telemetry_ingress(raw_evidence, binding_set)
    end
  end

  @spec process_telemetry_ingress(RawEvidence.t(), binary(), pos_integer()) ::
          {:ok, map()} | {:error, term()}
  def process_telemetry_ingress(%RawEvidence{} = raw_evidence, binding_set_id, version)
      when is_binary(binding_set_id) and is_integer(version) and version > 0 do
    with {:ok, %BindingSet{} = binding_set} <-
           Governance.fetch_binding_set(raw_evidence.mission_id, binding_set_id, version) do
      process_telemetry_ingress(raw_evidence, binding_set)
    end
  end

  @spec process_telemetry_ingress(RawEvidence.t()) ::
          {:ok, map()} | {:error, term()}
  def process_telemetry_ingress(%RawEvidence{} = raw_evidence) do
    with {:ok, %RawEvidence{} = resolved_raw_evidence} <- resolve_raw_evidence(raw_evidence) do
      Runtime.process_telemetry_ingress(resolved_raw_evidence)
    end
  end

  @spec process_and_persist_telemetry_ingress(RawEvidence.t(), BindingSet.t()) ::
          {:ok, map()} | {:error, term()}
  def process_and_persist_telemetry_ingress(
        %RawEvidence{} = raw_evidence,
        %BindingSet{} = binding_set
      ) do
    with {:ok, processing_result} <- process_telemetry_ingress(raw_evidence, binding_set) do
      Persistence.persist_processing_result(processing_result)
    end
  end

  @spec process_and_persist_telemetry_ingress(RawEvidence.t(), binary()) ::
          {:ok, map()} | {:error, term()}
  def process_and_persist_telemetry_ingress(%RawEvidence{} = raw_evidence, binding_set_id)
      when is_binary(binding_set_id) do
    with {:ok, processing_result} <- process_telemetry_ingress(raw_evidence, binding_set_id) do
      Persistence.persist_processing_result(processing_result)
    end
  end

  @spec process_and_persist_telemetry_ingress(RawEvidence.t(), binary(), pos_integer()) ::
          {:ok, map()} | {:error, term()}
  def process_and_persist_telemetry_ingress(
        %RawEvidence{} = raw_evidence,
        binding_set_id,
        version
      )
      when is_binary(binding_set_id) and is_integer(version) and version > 0 do
    with {:ok, processing_result} <-
           process_telemetry_ingress(raw_evidence, binding_set_id, version) do
      Persistence.persist_processing_result(processing_result)
    end
  end

  @spec process_and_persist_telemetry_ingress(RawEvidence.t()) ::
          {:ok, map()} | {:error, term()}
  def process_and_persist_telemetry_ingress(%RawEvidence{} = raw_evidence) do
    TelemetryProfiler.with_ingress_context(raw_evidence, fn ->
      ingress_started_at = System.monotonic_time()

      resolve_result =
        TelemetryProfiler.with_stage(:resolve, fn ->
          resolve_raw_evidence(raw_evidence)
        end)

      resolve_us = elapsed_us(ingress_started_at)

      case resolve_result do
        {:ok, %RawEvidence{} = resolved_raw_evidence} ->
          handle_resolved_ingress(resolved_raw_evidence, ingress_started_at, resolve_us)

        {:error, reason} ->
          TelemetryProfiler.record_ingress_result(
            raw_evidence,
            resolve_us: resolve_us,
            end_to_end_us: elapsed_us(ingress_started_at),
            error?: true
          )

          {:error, reason}
      end
    end)
  end

  defp handle_resolved_ingress(
         %RawEvidence{} = resolved_raw_evidence,
         ingress_started_at,
         resolve_us
       ) do
    runtime_started_at = System.monotonic_time()

    runtime_result =
      TelemetryProfiler.with_stage(:runtime, fn ->
        Runtime.process_telemetry_ingress(resolved_raw_evidence)
      end)

    runtime_us = elapsed_us(runtime_started_at)

    case runtime_result do
      {:ok, processing_result} ->
        finalize_persisted_ingress(
          resolved_raw_evidence,
          processing_result,
          ingress_started_at,
          resolve_us,
          runtime_us
        )

      {:error, reason} ->
        TelemetryProfiler.record_ingress_result(
          resolved_raw_evidence,
          resolve_us: resolve_us,
          runtime_us: runtime_us,
          end_to_end_us: elapsed_us(ingress_started_at),
          error?: true
        )

        {:error, reason}
    end
  end

  defp finalize_persisted_ingress(
         %RawEvidence{} = resolved_raw_evidence,
         processing_result,
         ingress_started_at,
         resolve_us,
         runtime_us
       ) do
    persistence_started_at = System.monotonic_time()

    persistence_result =
      TelemetryProfiler.with_stage(:persistence, fn ->
        Persistence.persist_processing_result(processing_result)
      end)

    persistence_us = elapsed_us(persistence_started_at)
    end_to_end_us = elapsed_us(ingress_started_at)

    TelemetryProfiler.record_ingress_result(
      resolved_raw_evidence,
      resolve_us: resolve_us,
      runtime_us: runtime_us,
      persistence_us: persistence_us,
      end_to_end_us: end_to_end_us,
      error?: match?({:error, _reason}, persistence_result),
      processing_result: processing_result
    )

    normalize_persistence_result(persistence_result)
  end

  defp normalize_persistence_result({:ok, persisted_result}), do: {:ok, persisted_result}
  defp normalize_persistence_result({:error, reason}), do: {:error, reason}

  defp resolve_raw_evidence(%RawEvidence{} = raw_evidence) do
    SourceEndpoints.resolve_raw_evidence(raw_evidence)
  end

  defp elapsed_us(started_at) when is_integer(started_at) do
    System.monotonic_time()
    |> Kernel.-(started_at)
    |> System.convert_time_unit(:native, :microsecond)
  end

  defp decode_raw_evidence_packets(%RawEvidence{protocol_family: protocol_family} = raw_evidence)
       when protocol_family in [:space_packet, :packet, :space_packet_stream] do
    with {:ok, %PacketRecord{} = packet_record} <- SpacePacketDecoder.decode(raw_evidence) do
      {:ok,
       %{
         packet_records: [packet_record],
         transfer_frame_records: [],
         protocol_anomalies: []
       }}
    end
  end

  defp decode_raw_evidence_packets(%RawEvidence{protocol_family: protocol_family} = raw_evidence)
       when protocol_family in [:tm, :tm_transfer_frame] do
    with {:ok, pipeline_state} <- TMFrameIngress.init(),
         {:ok, tm_result, <<>>, _pipeline_state, _continuity_state} <-
           TMFrameIngress.process(raw_evidence, pipeline_state, %{}, <<>>) do
      {:ok, tm_result}
    else
      {:ok, _tm_result, rest, _pipeline_state, _continuity_state} ->
        {:error, {:incomplete_tm_frame_bytes, byte_size(rest)}}
    end
  end

  defp decode_raw_evidence_packets(%RawEvidence{protocol_family: protocol_family}) do
    {:error, {:unsupported_ingress_protocol_family, protocol_family}}
  end

  defp execute_dispatches(
         %{
           packet_records: packet_records,
           transfer_frame_records: transfer_frame_records,
           protocol_anomalies: protocol_anomalies
         },
         %BindingSet{} = binding_set
       ) do
    with {:ok, dispatch_results} <- execute_dispatches(packet_records, binding_set) do
      {:ok,
       %{
         packet_records: packet_records,
         transfer_frame_records: transfer_frame_records,
         protocol_anomalies: protocol_anomalies,
         dispatch_results: dispatch_results
       }}
    end
  end

  defp execute_dispatches(packet_records, %BindingSet{} = binding_set)
       when is_list(packet_records) do
    Enum.reduce_while(packet_records, {:ok, []}, fn %PacketRecord{} = packet_record, {:ok, acc} ->
      with {:ok, %DispatchDecision{} = dispatch_decision} <-
             Dispatcher.dispatch(packet_record, binding_set),
           {:ok, outputs} <- Dispatcher.execute(packet_record, dispatch_decision) do
        {:cont,
         {:ok,
          acc ++
            [
              %{
                packet_record: packet_record,
                dispatch_decision: dispatch_decision,
                outputs: outputs
              }
            ]}}
      else
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp build_processing_result(%RawEvidence{} = raw_evidence, %{
         packet_records: packet_records,
         transfer_frame_records: transfer_frame_records,
         protocol_anomalies: protocol_anomalies,
         dispatch_results: dispatch_results
       }) do
    dispatch_decisions = Enum.map(dispatch_results, & &1.dispatch_decision)
    outputs = Enum.flat_map(dispatch_results, & &1.outputs)

    %{
      raw_evidence: raw_evidence,
      packet_records: packet_records,
      transfer_frame_records: transfer_frame_records,
      protocol_anomalies: protocol_anomalies,
      dispatch_decisions: dispatch_decisions,
      outputs: outputs,
      runtime_records: %{capability_records: [], action_requests: [], timer_events: []}
    }
  end

  defp validate_binding_set_mission(
         %RawEvidence{mission_id: mission_id},
         %BindingSet{mission_id: mission_id}
       ),
       do: :ok

  defp validate_binding_set_mission(
         %RawEvidence{mission_id: evidence_mission_id},
         %BindingSet{mission_id: binding_set_mission_id}
       ) do
    {:error, {:binding_set_mission_mismatch, evidence_mission_id, binding_set_mission_id}}
  end
end
