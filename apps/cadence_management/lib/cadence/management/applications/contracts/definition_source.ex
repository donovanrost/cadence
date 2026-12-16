defmodule Cadence.Management.Applications.Contracts.DefinitionSource do
  @moduledoc """
  An area's application definition, registered in
  `config :cadence_management, :application_definitions, [Module, ...]`. The registry lists the
  definitions in that order, then the ones it ships itself.
  """

  alias Cadence.Management.Applications.Contracts.ApplicationDefinition

  @callback definition() :: ApplicationDefinition.t()
end
