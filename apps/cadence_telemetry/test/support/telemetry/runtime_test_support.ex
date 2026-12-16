defmodule Cadence.RuntimeTestSupport do
  @moduledoc false
  # Data's runtime preparation: before and after a test, stop the missions the Data runtime holds
  # and reset the current-value store. `Cadence.RunningMissionsTestSupport` does Control's part too.

  alias Cadence.MissionRuntime.Engine
  alias Cadence.Telemetry.Storage.CurrentValueStore
  alias Cadence.Telemetry.Storage.CurrentValueStore.ETS

  def prepare_default_runtime do
    Cadence.DataCase.ensure_started!()
    Engine.stop_all_missions()
  end

  def cleanup_default_runtime do
    Engine.stop_all_missions()

    if telemetry_current_value_store_module() == ETS do
      CurrentValueStore.reset()
    end

    :ok
  end

  defp telemetry_current_value_store_module do
    :cadence_telemetry
    |> Application.get_env(:telemetry_current_value_store, [])
    |> Keyword.get(:module)
  end
end
