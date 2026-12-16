defmodule Cadence.Management.ActivationPolicy.SettingsSections do
  @moduledoc "Fleet's settings section: the governance (approval) setting."

  @behaviour Cadence.Contribution.Settings.SectionSource

  alias Cadence.Contribution.Settings.SectionDefinition
  alias Cadence.Management.ActivationPolicy
  alias Cadence.Management.ActivationPolicy.ApprovalAccess

  @impl true
  def settings_sections do
    [
      %SectionDefinition{
        id: ActivationPolicy.section_id(),
        title: "Governance",
        description:
          "Who has to agree before configuration changes and app activations take effect.",
        scopes: [:organization, :mission],
        provider: ActivationPolicy,
        field_flags: &ApprovalAccess.flags/4,
        fields: [
          SectionDefinition.enum_field(
            "approval_requirement",
            "Approval for changes and app activations",
            [
              {"direct", "Applies without approval"},
              {"independent", "Needs a second person's approval"}
            ],
            help:
              "Covers change sets in Setup › Changes, spacecraft configuration reviews, and app " <>
                "settings that need activation, such as decom. App settings that save " <>
                "immediately, such as limits, aren't covered."
          )
        ]
      }
    ]
  end
end
