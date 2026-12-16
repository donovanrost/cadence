defmodule Cadence.DataConnections.SourceWatermarks.Runtime.Plugin do
  @moduledoc """
  The source watermarks' plug-in of the Mission runtime: the sink that merges the watermarks the
  telemetry sink derived, the coalescer that writes them in bulk (the Data tree's first child,
  and the last to stop, #690), and the retention of the watermark tables.
  """

  @behaviour Cadence.MissionRuntime.Engine.Contracts.Plugin

  alias Cadence.DataConnections.SourceWatermarks.Runtime.OutputSink
  alias Cadence.DataConnections.SourceWatermarks.WatermarkCoalescer

  @impl true
  def output_sinks, do: [OutputSink]

  # Node-wide, and after the repo: it writes pending watermarks when it stops (#690).
  @impl true
  def children(:node, _policy), do: [WatermarkCoalescer]
  def children(_group, _policy), do: []

  @impl true
  def retention_rules, do: [Cadence.DataConnections.SourceWatermarks.Retention]
end
