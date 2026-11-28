defmodule Cadence.Repo.Migrations.DropBackfillLifecycleEventsAndHistoricalJobs do
  use Ecto.Migration

  # #1002: nothing has written `telemetry_backfill_lifecycle_events` since #702 deleted the
  # historical data workflow, and the dashboard products, data links and storage read API that read
  # it are gone. The workflow's job type leaves `Job` and `BackgroundJobRow` in the same change, so
  # its remaining rows (and the operator resolutions recorded against them) go here: a fetch or
  # list that met one would otherwise raise on the missing job type (platform's #1009 review).
  # Dev data is disposable; nothing is backfilled.
  def up do
    execute(
      "DELETE FROM job_outcome_resolutions WHERE job_type = 'telemetry_historical_data_workflow'"
    )

    execute("DELETE FROM background_jobs WHERE job_type = 'telemetry_historical_data_workflow'")
    drop(table(:telemetry_backfill_lifecycle_events))
  end

  def down do
    raise Ecto.MigrationError, message: "the backfill lifecycle table and jobs are not restored"
  end
end
