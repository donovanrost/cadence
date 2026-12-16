defmodule Cadence.DataConnections.SourceWatermarks.Runtime.OutputSink do
  @moduledoc """
  The source watermarks' output sink of the Mission runtime: it merges the watermark attributes
  the sinks before it derived (`persisted[:source_watermarks]`) into the coalescer, in memory,
  when source watermark events are enabled (`SourceWatermarks.enabled?/1`).

  It runs after the telemetry sink has written and before any sink has published, so a watermark
  is always merged before the observation facts that announce its samples.
  """

  @behaviour Cadence.MissionRuntime.Engine.Contracts.OutputSink

  alias Cadence.DataConnections.SourceWatermarks

  @impl true
  def init(_plugin_policy), do: nil

  @impl true
  def persist(nil, _prepared_results, opts, persisted) do
    if SourceWatermarks.enabled?(opts),
      do: :ok = SourceWatermarks.observe_many(Map.get(persisted, :source_watermarks, []), opts)

    {:ok, persisted}
  end
end
