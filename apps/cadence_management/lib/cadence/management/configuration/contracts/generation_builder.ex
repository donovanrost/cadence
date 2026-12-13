defmodule Cadence.Management.Configuration.Contracts.GenerationBuilder do
  @moduledoc """
  What the configuration change set asks of the runtime activation builder (DEC-C5-4). A change
  set apply and its compatibility checks need to know what a profile-framed apply would do to the
  running fleet: Control owns that knowledge and implements this behaviour; Management owns the
  question, so it calls through the configured module and names no Control module.

  Inversion (DEC-SP-4): config :cadence_management, :configuration_generation

  `build/1` runs inside the apply transaction. The impact callbacks are read-only and bounded in
  queries by the number of ids, not by it.
  """

  @type id :: String.t()

  @callback build(map()) :: {:ok, nil | map()} | {:error, term()}
  @callback selections(id(), id(), [map()]) :: map()
  @callback changed_spacecraft(id(), id(), [id()]) :: [id()]
  @callback apid_impact(id(), id(), [id()]) :: map()
  @callback switch_impact(id(), id(), [id()]) :: map()
  @callback catalog_impact(id(), id(), [id()]) :: map()
  @callback withdrawn_impact(id(), id(), [id()]) :: [map()]

  @optional_callbacks selections: 3, withdrawn_impact: 3
end
