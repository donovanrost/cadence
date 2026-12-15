defmodule Cadence.Data.Telemetry.Runtime.Plugin do
  @moduledoc """
  Telemetry's plug-in of the Mission runtime: the definition-bound telemetry handler family.
  """

  @behaviour Cadence.Data.Runtime.Contracts.Plugin

  alias Cadence.Data.Telemetry.Handlers.DefinitionBoundTelemetryHandler

  @impl true
  def families, do: %{definition_bound_telemetry: DefinitionBoundTelemetryHandler}
end
