defmodule Cadence.Management.ActivationPolicy.SettingsSections do
  @moduledoc "Fleet's settings section: the governance (approval) setting."

  @behaviour Cadence.Management.Applications.Contracts.SettingsSectionSource

  alias Cadence.Management.ActivationPolicy
  alias Cadence.Management.ActivationPolicy.ApprovalAccess
  alias Cadence.Management.Applications.Contracts.SettingsSectionDefinition

  @impl true
  def settings_sections do
    [
      %SettingsSectionDefinition{
        id: ActivationPolicy.section_id(),
        title: "Governance",
        description:
          "Who has to agree before configuration changes and app activations take effect.",
        scopes: [:organization, :mission],
        provider: ActivationPolicy,
        field_flags: &ApprovalAccess.flags/4,
        fields: [
          SettingsSectionDefinition.enum_field(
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
