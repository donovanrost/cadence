defmodule Cadence.Contribution.Settings.SectionSource do
  @moduledoc """
  An area's settings sections, registered in
  `config :cadence_management, :settings_sections, [Module, ...]`. `Cadence.Management.Settings`
  lists them in that order, ahead of the sections installed applications contribute.
  """

  alias Cadence.Contribution.Settings.SectionDefinition

  @callback settings_sections() :: [SectionDefinition.t()]
end
