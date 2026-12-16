defmodule Cadence.Fleet.Applications.Contracts.DefinitionSource do
  @moduledoc """
  An area's application definition, registered in
  `config :cadence_fleet, :application_definitions, [Module, ...]`. The registry lists the
  definitions in that order, then the ones it ships itself.

  Inversion (DEC-SP-4): config :cadence_fleet, :application_definitions
  """

  alias Cadence.Fleet.Applications.Contracts.ApplicationDefinition

  @callback definition() :: ApplicationDefinition.t()
end
