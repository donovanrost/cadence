defmodule Cadence.Telemetry.Storage.Runtime.PluginSinks do
  @moduledoc """
  The write path of a caller with no runtime, finished through the engine's sinks.

  The telemetry sink has written, so the sinks after it (the source-watermark merge, the semantic
  observations) run over what it returned and every sink then announces, in the order the engine
  runs them (`Engine.Sinks.persist_after/4`). The sinks are the configured plug-ins' over this
  storage policy, as the engine composes them. It is a runtime plug-in module of the Telemetry
  area: the only part of the storage write path that names the Mission runtime's engine.
  """

  alias Cadence.MissionRuntime.Engine.{Plugins, Sinks}
  alias Cadence.Telemetry.Storage.Runtime.OutputSink

  @doc "Completes `persisted`, the result of the telemetry sink's write, through the other sinks."
  @spec finish(map(), map(), keyword()) :: term()
  def finish(policy, persisted, opts) do
    plugins = Enum.map(Plugins.all(), &{&1, %{telemetry_storage_policy: policy}})
    Sinks.persist_after(Sinks.init_all(plugins), OutputSink, persisted, opts)
  end
end
