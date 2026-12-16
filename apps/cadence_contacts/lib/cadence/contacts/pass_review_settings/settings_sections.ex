defmodule Cadence.Contacts.PassReviewSettings.SettingsSections do
  @moduledoc "Contacts' settings section: when a pass counts as realized, and the fleet's target."

  @behaviour Cadence.Contribution.Settings.SectionSource

  alias Cadence.Contacts.PassReviewSettings
  alias Cadence.Contacts.PassReviewSettings.Section
  alias Cadence.Contribution.Settings.SectionDefinition

  @impl true
  def settings_sections do
    [
      %SectionDefinition{
        id: PassReviewSettings.section_id(),
        title: "Pass review",
        description: "When a pass counts as realized, and the fleet's realization target.",
        scopes: [:organization, :mission],
        provider: Section,
        fields: [
          SectionDefinition.ratio_field(
            "pass_realized_threshold",
            "A pass counts as realized at",
            help: "The share of its planned window it must fly."
          ),
          SectionDefinition.ratio_field("realization_target", "Fleet realization target")
        ]
      }
    ]
  end
end
