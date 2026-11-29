defmodule Cadence.Repo.Migrations.AddPriorityToBackgroundJobs do
  use Ecto.Migration

  # #1272: interactive work (0) is claimed ahead of bulk recompute (1). The value comes from
  # `Cadence.Jobs.Job.priority/1`; this backfill mirrors it for the rows already queued.
  def up do
    alter table(:background_jobs) do
      add(:priority, :smallint, null: false, default: 1)
    end

    execute(
      "UPDATE background_jobs SET priority = 0 WHERE job_type = 'contact_schedule_operation'"
    )

    create(
      index(:background_jobs, [:priority, :inserted_at, :job_id],
        name: :background_jobs_queued_claim_idx,
        where: "status = 'queued'"
      )
    )
  end

  def down do
    drop(
      index(:background_jobs, [:priority, :inserted_at, :job_id],
        name: :background_jobs_queued_claim_idx
      )
    )

    alter table(:background_jobs) do
      remove(:priority)
    end
  end
end
