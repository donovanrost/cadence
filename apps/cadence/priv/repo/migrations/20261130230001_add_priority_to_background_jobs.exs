defmodule Cadence.Repo.Migrations.AddPriorityToBackgroundJobs do
  use Ecto.Migration

  # #1272: interactive work (0) is claimed ahead of bulk recompute (1). The value comes from
  # `Cadence.Jobs.Job.priority/1`; this backfill mirrors it for the rows already queued.
  #
  # Renumbered from 20261130230000, which #1268's operational-events index also used. A database
  # that ran this one under the old version already has the column and the index, so each step is
  # idempotent.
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
