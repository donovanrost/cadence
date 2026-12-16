defmodule Cadence.MissionRuntime.Ingress do
  @moduledoc """
  Public data-plane ingress boundary.

  Callers provide exact raw evidence whose source-endpoint identity has already
  been resolved by the control handoff. The boundary owns runtime execution,
  persistence, and ingress latency instrumentation without querying another
  plane.
  """

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Engine.IngressBackpressureMonitor
  alias Cadence.MissionRuntime.Engine.IngressEvidence
  alias Cadence.MissionRuntime.Engine.Persistence
  alias Cadence.MissionRuntime.Ingress.Profiler, as: TelemetryProfiler

  @doc """
  A mission's ingest backpressure (#83): contacts whose ingest buffer is near full, dropped
  frames, and what resolved recently. Read by the `ingress_backpressure` attention source.
  """
  defdelegate backpressure(mission_id), to: IngressBackpressureMonitor, as: :snapshot

  @doc "Records an operator's acknowledgement of a contact's dropped frames (#83)."
  defdelegate acknowledge_dropped_frames(mission_id, key, actor),
    to: IngressBackpressureMonitor,
    as: :acknowledge

  @spec process_and_persist(TelemetryProfiler.dependency(), RawEvidence.t()) ::
          {:ok, Engine.processing_result()} | {:error, term()}
  def process_and_persist(profiler, %RawEvidence{} = raw_evidence) do
    TelemetryProfiler.with_ingress_context(profiler, raw_evidence, fn ->
      ingress_started_at = System.monotonic_time()

      resolve_result =
        TelemetryProfiler.with_stage(:resolve, fn -> IngressEvidence.validate(raw_evidence) end)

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

  @spec process_and_persist(RawEvidence.t()) ::
          {:ok, Engine.processing_result()} | {:error, term()}
  def process_and_persist(%RawEvidence{} = raw_evidence) do
    process_and_persist(TelemetryProfiler, raw_evidence)
  end

  defp handle_resolved_ingress(resolved_raw_evidence, ingress_started_at, resolve_us) do
    runtime_started_at = System.monotonic_time()

    runtime_result =
      TelemetryProfiler.with_stage(:runtime, fn ->
        Engine.process_telemetry_ingress(resolved_raw_evidence)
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
         resolved_raw_evidence,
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

    persistence_result
  end

  defp elapsed_us(started_at) do
    System.monotonic_time()
    |> Kernel.-(started_at)
    |> System.convert_time_unit(:native, :microsecond)
  end
end
