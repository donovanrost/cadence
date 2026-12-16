import Config

# The Reads layer's own configuration. Platform's, Data's, Management's and Control's are imported
# by `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so a layer file
# never imports the layer below.

# The organization audit's sources, in the order the log merges them (a mission's sources in turn,
# then the organization's own). Each lives with the area that owns its records and implements
# Cadence.Contribution.Audit.Source; a deployment without an area leaves its source out.
config :cadence_reads, :organization_audit_sources, [
  Cadence.Fleet.AuditSources.RevisionEvents,
  Cadence.Workspace.OrganizationAudit.SettingsEvents,
  Cadence.Commanding.AuditSources.CommandEvents,
  Cadence.Telemetry.AuditSources.AlarmEvents,
  Cadence.ContactPlanning.AuditSources.PlanEvents,
  Cadence.ContactPlanning.AuditSources.PolicyEvents,
  Cadence.Contacts.AuditSources.ContactEvents,
  Cadence.Fleet.AuditSources.ModelEvents,
  Cadence.DataConnections.AuditSources.DataSourceEvents,
  Cadence.Workspace.OrganizationAudit.DashboardEvents,
  Cadence.Workspace.OrganizationAudit.DashboardConfigEvents,
  Cadence.Workspace.OrganizationAudit.AccessEvents,
  Cadence.GroundNetwork.AuditSources.ProviderAccountEvents,
  Cadence.Workspace.OrganizationAudit.AccountEvents,
  Cadence.Workspace.OrganizationAudit.PlatformEvents
]

# No dev.exs or prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() == :test, do: import_config("test.exs")
