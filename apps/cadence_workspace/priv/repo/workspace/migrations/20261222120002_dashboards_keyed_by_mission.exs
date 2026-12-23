defmodule Cadence.Repo.Migrations.DashboardsKeyedByMission do
  @moduledoc """
  #1294: a dashboard's id is unique within its mission, not across every tenant. A kept id on
  import used to collide with any other organization's or mission's dashboard, and the refusal told
  the importer that one existed. The key becomes `(mission_id, dashboard_id)` (mission ids are
  globally unique), the redundant `dashboards_scope_idx` goes, and the seven tables that point at a
  dashboard point at both columns. Every query already names the mission.

  Existing ids are already globally unique, so the new key holds for them as they are.
  """
  use Ecto.Migration

  def up do
    execute(
      "ALTER TABLE workspace.dashboard_deployments DROP CONSTRAINT dashboard_deployments_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_investigation_presets DROP CONSTRAINT dashboard_investigation_presets_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_lifecycle_events DROP CONSTRAINT dashboard_lifecycle_events_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_shares DROP CONSTRAINT dashboard_shares_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_snapshots DROP CONSTRAINT dashboard_snapshots_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_user_preferences DROP CONSTRAINT dashboard_user_preferences_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_versions DROP CONSTRAINT dashboard_versions_dashboard_fk"
    )

    execute("""
    ALTER TABLE workspace.dashboards
      DROP CONSTRAINT dashboards_pkey,
      ADD CONSTRAINT dashboards_pkey PRIMARY KEY (mission_id, dashboard_id)
    """)

    execute("DROP INDEX workspace.dashboards_scope_idx")

    execute("""
    ALTER TABLE workspace.dashboard_deployments
      ADD CONSTRAINT dashboard_deployments_dashboard_fk FOREIGN KEY (mission_id, dashboard_id)
        REFERENCES workspace.dashboards(mission_id, dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_investigation_presets
      ADD CONSTRAINT dashboard_investigation_presets_dashboard_fk FOREIGN KEY (mission_id, dashboard_id)
        REFERENCES workspace.dashboards(mission_id, dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_lifecycle_events
      ADD CONSTRAINT dashboard_lifecycle_events_dashboard_fk FOREIGN KEY (mission_id, dashboard_id)
        REFERENCES workspace.dashboards(mission_id, dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_shares
      ADD CONSTRAINT dashboard_shares_dashboard_fk FOREIGN KEY (mission_id, dashboard_id)
        REFERENCES workspace.dashboards(mission_id, dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_snapshots
      ADD CONSTRAINT dashboard_snapshots_dashboard_fk FOREIGN KEY (mission_id, dashboard_id)
        REFERENCES workspace.dashboards(mission_id, dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_user_preferences
      ADD CONSTRAINT dashboard_user_preferences_dashboard_fk FOREIGN KEY (mission_id, dashboard_id)
        REFERENCES workspace.dashboards(mission_id, dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_versions
      ADD CONSTRAINT dashboard_versions_dashboard_fk FOREIGN KEY (mission_id, dashboard_id)
        REFERENCES workspace.dashboards(mission_id, dashboard_id) ON DELETE CASCADE
    """)
  end

  def down do
    execute(
      "ALTER TABLE workspace.dashboard_deployments DROP CONSTRAINT dashboard_deployments_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_investigation_presets DROP CONSTRAINT dashboard_investigation_presets_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_lifecycle_events DROP CONSTRAINT dashboard_lifecycle_events_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_shares DROP CONSTRAINT dashboard_shares_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_snapshots DROP CONSTRAINT dashboard_snapshots_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_user_preferences DROP CONSTRAINT dashboard_user_preferences_dashboard_fk"
    )

    execute(
      "ALTER TABLE workspace.dashboard_versions DROP CONSTRAINT dashboard_versions_dashboard_fk"
    )

    execute("""
    CREATE UNIQUE INDEX dashboards_scope_idx ON workspace.dashboards
      USING btree (mission_id, dashboard_id)
    """)

    execute("""
    ALTER TABLE workspace.dashboards
      DROP CONSTRAINT dashboards_pkey,
      ADD CONSTRAINT dashboards_pkey PRIMARY KEY (dashboard_id)
    """)

    execute("""
    ALTER TABLE workspace.dashboard_deployments
      ADD CONSTRAINT dashboard_deployments_dashboard_fk FOREIGN KEY (dashboard_id)
        REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_investigation_presets
      ADD CONSTRAINT dashboard_investigation_presets_dashboard_fk FOREIGN KEY (dashboard_id)
        REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_lifecycle_events
      ADD CONSTRAINT dashboard_lifecycle_events_dashboard_fk FOREIGN KEY (dashboard_id)
        REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_shares
      ADD CONSTRAINT dashboard_shares_dashboard_fk FOREIGN KEY (dashboard_id)
        REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_snapshots
      ADD CONSTRAINT dashboard_snapshots_dashboard_fk FOREIGN KEY (dashboard_id)
        REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_user_preferences
      ADD CONSTRAINT dashboard_user_preferences_dashboard_fk FOREIGN KEY (dashboard_id)
        REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE
    """)

    execute("""
    ALTER TABLE workspace.dashboard_versions
      ADD CONSTRAINT dashboard_versions_dashboard_fk FOREIGN KEY (dashboard_id)
        REFERENCES workspace.dashboards(dashboard_id) ON DELETE CASCADE
    """)
  end
end
