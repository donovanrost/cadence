defmodule Cadence.Management.MissionModels.Contracts.WithdrawnDecisions do
  @moduledoc """
  The withdrawal behind a composition's `:withdrawn` pin, asked by the composition pin rules.
  Control owns model promotion and implements this behaviour.

  Inversion (DEC-SP-4): config :cadence_management, :withdrawn_decisions
  """

  @callback composition_decision(String.t(), String.t(), String.t()) :: map() | nil
end
