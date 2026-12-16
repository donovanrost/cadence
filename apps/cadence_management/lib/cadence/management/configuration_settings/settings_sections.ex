defmodule Cadence.Management.ConfigurationSettings.SettingsSections do
  @moduledoc """
  Fleet's settings section: how applying a change set reaches the running mission. It is not in
  the Settings section list; the console's Settings view reads and writes it through its provider.
  """

  @behaviour Cadence.Contribution.Settings.SectionSource

  alias Cadence.Contribution.Settings.SectionDefinition
  alias Cadence.Management.ConfigurationSettings
  alias Cadence.Management.ConfigurationSettings.Section

  @impl true
  def settings_sections do
    [
      %SectionDefinition{
        id: ConfigurationSettings.section_id(),
        title: "Configuration",
        description: "How applying a change set reaches the running mission.",
        scopes: [:organization, :mission],
        provider: Section,
        listed: false,
        fields: [
          SectionDefinition.field(
            "profile_framing_generations",
            "Profile framing changes reach the runtime",
            :boolean,
            help: "Applying a change to a profile's framing also activates it for its spacecraft."
          )
        ]
      }
    ]
  end
end
