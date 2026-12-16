defmodule Cadence.Management.Applications.Contracts.SettingsSectionSource do
  @moduledoc """
  An area's settings sections, registered in
  `config :cadence_management, :settings_sections, [Module, ...]`. `Cadence.Management.Settings`
  lists them in that order, ahead of the sections installed applications contribute.
  """

  alias Cadence.Management.Applications.Contracts.SettingsSectionDefinition

  @callback settings_sections() :: [SettingsSectionDefinition.t()]
end
