defmodule Cadence.Repo.Migrations.ContactPlanVersionPassStats do
  @moduledoc """
  R59 (DEC-R59-1): a plan version is immutable, and so are its selected and locked passes, so the
  totals the plan list shows (count, first start, last end, whole seconds) are written once, when
  the version is built, instead of being aggregated over the passes of every plan on every read.
  Existing versions are backfilled from their refs.
  """
  use Ecto.Migration

  def up do
    execute("""
    ALTER TABLE contact_planning.contact_plan_versions
      ADD COLUMN pass_count integer NOT NULL DEFAULT 0,
      ADD COLUMN passes_start_at timestamp without time zone,
      ADD COLUMN passes_end_at timestamp without time zone,
      ADD COLUMN pass_seconds bigint NOT NULL DEFAULT 0
    """)

    execute("""
    UPDATE contact_planning.contact_plan_versions v
       SET pass_count = s.passes,
           passes_start_at = s.starts_at,
           passes_end_at = s.ends_at,
           pass_seconds = s.seconds
      FROM (
        SELECT ref.organization_id, ref.mission_id, ref.contact_plan_id, ref.contact_plan_version,
               count(*) AS passes,
               min(snapshot.starts_at) AS starts_at,
               max(snapshot.ends_at) AS ends_at,
               coalesce(sum(floor(extract(epoch from snapshot.ends_at - snapshot.starts_at))), 0)::bigint AS seconds
          FROM contact_planning.contact_plan_opportunity_refs ref
          JOIN contact_planning.contact_opportunity_snapshots snapshot
            ON snapshot.contact_opportunity_snapshot_id = ref.contact_opportunity_snapshot_id
         WHERE ref.disposition IN ('selected', 'locked')
         GROUP BY 1, 2, 3, 4
      ) s
     WHERE v.organization_id = s.organization_id AND v.mission_id = s.mission_id
       AND v.contact_plan_id = s.contact_plan_id AND v.version = s.contact_plan_version
    """)
  end

  def down do
    raise "Cadence migrations cannot be rolled back; run dev/stack reset"
  end
end
