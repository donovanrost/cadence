import Config

# The Control layer's own configuration. Platform's, Data's and Management's are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so a layer file never
# imports the layer below.

# The Control layer's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root
# merges every layer's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_control, :job_handlers, %{
  contact_schedule_operation:
    {Cadence.Control.Contacts.ScheduleOperations, :execute_enqueued_run},
  replay_telemetry_scope: {Cadence.Control.Replay, :execute_enqueued_run},
  managed_questdb_provisioning:
    {Cadence.Control.DataSources.ManagedQuestDBProvisioningJobs, :execute_enqueued_run},
  tsdb_backend_lifecycle:
    {Cadence.Control.DataSources.TSDBBackendLifecycleJobs, :execute_enqueued_run},
  pass_prediction: {Cadence.Control.PassPrediction, :execute_enqueued_run},
  ephemeris_upload: {Cadence.Control.Providers.EphemerisUploads, :execute_enqueued_run}
}

# What the mission reconciler tells when a generation is applied, in order
# (Cadence.Control.Missions.GenerationObservers).
config :cadence_control, :generation_observers, [Cadence.Control.Alarms.GenerationObserver]

# The processes other areas run inside each mission's control tree, in start order
# (Cadence.Control.Missions.Contracts.MissionProcess): the delivery listeners, then the contact
# scheduler. Fleet's mission supervisor names neither.
config :cadence_control, :mission_processes, [
  Cadence.Control.DeliveryListeners.MissionProcess,
  Cadence.Control.Contacts.MissionProcess
]

# Who guards a switch of a platform-wide data binding
# (Cadence.Control.DataSourceWrites.Contracts.SwitchGuard): the Workspace's blast-radius check.
config :cadence_control, :switch_guard, Cadence.Control.PlatformBindings

# The QuestDB schema a managed QuestDB source is provisioned with
# (Cadence.Control.DataSources.Contracts.QuestDBSchema): the telemetry store's.
config :cadence_control, :questdb_schema, Cadence.Control.TelemetryProbes.QuestDBSchema

config :cadence_control,
  data_source_probe_scheduler: [
    enabled?: true,
    interval_ms: 60_000,
    max_concurrency: 4,
    probe_timeout_ms: 5_000
  ],
  contact_scheduler: [enabled: true, safety_poll_interval_ms: 60_000],
  contact_scheduler_global_safety: [enabled: false, safety_poll_interval_ms: 300_000],
  provider_reservation_reconciler: [
    enabled: true,
    safety_poll_interval_ms: 5_000,
    max_concurrency: 4
  ],
  command_dispatcher: [
    enabled: true,
    safety_poll_interval_ms: 60_000,
    lane_safety_poll_interval_ms: 60_000
  ],
  command_verifier_scheduler: [enabled: true, safety_poll_interval_ms: 60_000]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
