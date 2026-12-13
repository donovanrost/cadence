import Config

# The durable queue is platform-owned; executable domain handlers are wired at
# composition roots. Keep this registration independently importable for
# applications that exercise Cadence jobs without loading the full web config.
config :cadence, :job_handlers, %{
  contact_schedule_operation:
    {Cadence.Control.Contacts.ScheduleOperations, :execute_enqueued_run},
  replay_telemetry_scope: {Cadence.Control.Replay, :execute_enqueued_run},
  telemetry_latest_value_rebuild: {Cadence.Reads.TelemetryLatestValues, :execute_enqueued_run},
  derived_telemetry_evaluation: {Cadence.Control.DerivedTelemetry, :execute_enqueued_run},
  derived_telemetry_latest_value_rebuild:
    {Cadence.Reads.DerivedTelemetryLatestValues, :execute_enqueued_run},
  telemetry_limit_evaluation: {Cadence.Data.Limits, :execute_enqueued_run},
  telemetry_latest_limit_state_refresh:
    {Cadence.Reads.TelemetryLatestLimitStates, :execute_enqueued_refresh_run},
  telemetry_latest_limit_state_rebuild:
    {Cadence.Reads.TelemetryLatestLimitStates, :execute_enqueued_run},
  mission_event_rebuild: {Cadence.Reads.MissionEvents.Projection, :execute_enqueued_run},
  catalog_import_run: {Cadence.Management.Catalog, :execute_enqueued_run},
  managed_questdb_provisioning:
    {Cadence.Control.DataSources.ManagedQuestDBProvisioningJobs, :execute_enqueued_run},
  tsdb_backend_lifecycle:
    {Cadence.Control.DataSources.TSDBBackendLifecycleJobs, :execute_enqueued_run},
  pass_prediction: {Cadence.Control.PassPrediction, :execute_enqueued_run},
  ephemeris_upload: {Cadence.Control.Providers.EphemerisUploads, :execute_enqueued_run}
}
