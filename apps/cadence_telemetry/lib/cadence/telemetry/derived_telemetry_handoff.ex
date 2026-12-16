defmodule Cadence.Telemetry.DerivedTelemetryHandoff do
  @moduledoc """
  Control-plane handoff for governed derived-telemetry evaluation.

  Each run receives an immutable snapshot of the currently approved
  definitions so data-plane execution never queries management state.
  """

  alias Cadence.Fleet.Governance
  alias Cadence.Telemetry.DerivedTelemetry, as: DataDerivedTelemetry
  alias Cadence.Telemetry.DerivedTelemetry.Run

  @spec evaluate(binary(), keyword()) :: {:ok, Run.t()} | {:error, term()}
  def evaluate(mission_id, opts \\ []) when is_binary(mission_id) and is_list(opts) do
    mission_id
    |> evaluation_opts(opts)
    |> then(&DataDerivedTelemetry.evaluate(mission_id, &1))
  end

  @spec start_evaluate(binary(), keyword()) :: {:ok, Run.t()} | {:error, term()}
  def start_evaluate(mission_id, opts \\ []) when is_binary(mission_id) and is_list(opts) do
    mission_id
    |> evaluation_opts(opts)
    |> then(&DataDerivedTelemetry.start_evaluate(mission_id, &1))
  end

  defp evaluation_opts(mission_id, opts) do
    Keyword.put(opts, :definitions, Governance.list_derived_definitions(mission_id))
  end
end
