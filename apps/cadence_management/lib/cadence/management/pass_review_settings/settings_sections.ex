defmodule Cadence.Management.PassReviewSettings.SettingsSections do
  @moduledoc "Contacts' settings section: when a pass counts as realized, and the fleet's target."

  @behaviour Cadence.Management.Applications.Contracts.SettingsSectionSource

  alias Cadence.Management.Applications.Contracts.SettingsSectionDefinition
  alias Cadence.Management.PassReviewSettings
  alias Cadence.Management.PassReviewSettings.Section

  @impl true
  def settings_sections do
    [
      %SettingsSectionDefinition{
        id: PassReviewSettings.section_id(),
        title: "Pass review",
        description: "When a pass counts as realized, and the fleet's realization target.",
        scopes: [:organization, :mission],
        provider: Section,
        fields: [
          SettingsSectionDefinition.ratio_field(
            "pass_realized_threshold",
            "A pass counts as realized at",
            help: "The share of its planned window it must fly."
          ),
          SettingsSectionDefinition.ratio_field("realization_target", "Fleet realization target")
        ]
      }
    ]
  end
end
