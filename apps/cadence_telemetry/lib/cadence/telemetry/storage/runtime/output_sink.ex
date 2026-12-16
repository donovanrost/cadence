defmodule Cadence.Telemetry.Storage.Runtime.OutputSink do
  @moduledoc """
  Telemetry's output sink of the Mission runtime: the engine's `Sample`s are written to the
  observation history, the identity states and the current values (`Storage`), and announced as
  `ObservationsCommitted` once every sink has persisted.

  The sink's state is the storage policy. `persist/4` hands the source-watermark attributes it
  derived to the sinks after it in `persisted[:source_watermarks]`, and `publish/3` announces the
  envelopes it wrote (`persisted[:observation_envelopes]`).

  On the ingress hot path (`hot_path?/1`) the samples are recorded as current values before the
  journal-backed persistence runs, when the current-value store allows it. When a partition starts
  (`partition_started/2`) the current values are seeded from the durable history
  (`CurrentValueSeed`).
  """

  @behaviour Cadence.MissionRuntime.Engine.Contracts.OutputSink

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.Storage.{CurrentValueStore, Storage}
  alias Cadence.Telemetry.Storage.Runtime.CurrentValueSeed

  @impl true
  def init(%{telemetry_storage_policy: policy}), do: policy

  @impl true
  def accepts?(output), do: match?(%Sample{}, output)

  @impl true
  def persist(policy, prepared_results, opts, persisted) do
    with {:ok, written} <- Storage.write_prepared_results(policy, prepared_results, opts) do
      {:ok, Map.merge(persisted, written)}
    end
  end

  @impl true
  def publish(policy, opts, persisted), do: Storage.publish_written(policy, persisted, opts)

  @impl true
  def partition_started(policy, ctx), do: CurrentValueSeed.start(policy, ctx)

  @impl true
  def hot_path?(policy), do: CurrentValueStore.hot_path_safe?(policy.current_value_store_policy)

  @impl true
  def record_hot_path(policy, ctx, samples) do
    %{raw_evidence: raw_evidence, organization_id: organization_id} = ctx

    storage_opts =
      [
        organization_id: organization_id,
        source_endpoint_id: raw_evidence.source_endpoint_ref || raw_evidence.source_ref,
        recorded_at: raw_evidence.receipt_time
      ]
      |> Enum.reject(fn {_key, value} -> is_nil(value) or value == "" end)

    with {:ok, enriched} <- Storage.enrich_samples(policy, samples, storage_opts) do
      CurrentValueStore.record_samples(policy.current_value_store_policy, enriched)
    end
  end
end
