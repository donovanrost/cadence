defmodule Cadence.Repo.Migrations.AddPriorityToBackgroundJobs do
  use Ecto.Migration

  # #1272: interactive work (0) is claimed ahead of bulk recompute (1). The value comes from
  # `Cadence.Platform.Jobs.Contracts.Job.priority/1`; this backfill mirrors it for the rows already queued.
  #
  # Idempotent: this first merged as 20261130230000, the same version as
  # index_operational_events_for_source_telemetry (#1268), so a database may already have the
  # column and index under the old version.
  def up do
    alter table(:background_jobs) do
      add_if_not_exists(:priority, :smallint, null: false, default: 1)
    end

    execute(
      "UPDATE background_jobs SET priority = 0 WHERE job_type = 'contact_schedule_operation'"
    )

    create_if_not_exists(
      index(:background_jobs, [:priority, :inserted_at, :job_id],
        name: :background_jobs_queued_claim_idx,
        where: "status = 'queued'"
      )
    )
  end

  def down do
    drop_if_exists(
      index(:background_jobs, [:priority, :inserted_at, :job_id],
        name: :background_jobs_queued_claim_idx
      )
    )

    alter table(:background_jobs) do
      remove_if_exists(:priority, :smallint)
    end
  end
end
