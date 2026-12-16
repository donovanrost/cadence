defmodule Cadence.Data.Semantics.Runtime.Plugin do
  @moduledoc """
  The semantic observations' plug-in of the Mission runtime: the sink that persists the
  observations (and, in their transaction, the alarm episodes) of a batch.
  """

  @behaviour Cadence.MissionRuntime.Engine.Contracts.Plugin

  alias Cadence.Data.Semantics.Runtime.OutputSink

  @impl true
  def output_sinks, do: [OutputSink]
end
