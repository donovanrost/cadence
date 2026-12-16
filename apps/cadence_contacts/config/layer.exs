import Config

# The Contacts area's own configuration. Platform's and the areas below it are imported by
# `config.exs` (or the root's): a file is imported once per load (DEC-AM-2), so an area file never
# imports the one below.

# The area's durable job handlers, by job type (Cadence.Platform.Jobs.Handler). The root merges
# every app's map in dependency order (Cadence.RootComposition.job_handlers/0).
config :cadence_contacts, :job_handlers, %{
  contact_schedule_operation:
    {Cadence.Contacts.Bookings.ScheduleOperations, :execute_enqueued_run}
}

config :cadence_contacts,
  contact_scheduler: [enabled: true, safety_poll_interval_ms: 60_000],
  contact_scheduler_global_safety: [enabled: false, safety_poll_interval_ms: 300_000],
  provider_reservation_reconciler: [
    enabled: true,
    safety_poll_interval_ms: 5_000,
    max_concurrency: 4
  ]

# No prod.exs: production values are runtime config (the web project's runtime.exs).
if config_env() in [:dev, :test], do: import_config("#{config_env()}.exs")
