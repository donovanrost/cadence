defmodule Cadence.Repo.Migrations.TimelineConsoleKind do
  @moduledoc """
  R45 (QA-2311, QA-3002): the Timeline's console kind (`limit | contact | command | config |
  operator | data`) as a SQL function, so a page filtered by kind is filtered in each store
  before its rows are read, not after the merge. The function is the rule of
  `Cadence.Workspace.EventLog.Classify.kind/1` in the same order; a test holds the two equal over
  the grid of inputs. `timeline_category/2` is the category an operational event projects to
  (`Cadence.Workspace.MissionEvents.Projection`).
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE FUNCTION workspace.timeline_console_kind(kind text, source_record_kind text, category text)
    RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT CASE
        WHEN kind LIKE 'source\\_%' OR kind LIKE '%watermark%' THEN 'data'
        WHEN kind LIKE 'limit\\_definition\\_%' THEN 'config'
        WHEN kind LIKE '%contact%' THEN 'contact'
        WHEN source_record_kind = 'limit_event' OR kind = 'limit_violation' THEN 'limit'
        WHEN source_record_kind = 'contact_action' THEN 'contact'
        WHEN source_record_kind = 'managed_action_request' THEN 'command'
        WHEN source_record_kind IN ('combined_downlink_record', 'downlink_diagnostic') THEN 'contact'
        WHEN kind = 'binding_set_activated' OR source_record_kind = 'config_revision' THEN 'config'
        WHEN category = 'transport' THEN 'contact'
        WHEN category = 'runtime' THEN 'config'
        WHEN category = 'health' THEN 'data'
        ELSE 'operator'
      END
    $$
    """)

    execute("""
    CREATE FUNCTION workspace.timeline_category(category text, kind text)
    RETURNS text LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT CASE
        WHEN kind IN ('binding_set_activated', 'managed_capability_initialized',
                      'managed_capability_record_handled', 'managed_capability_timer_handled',
                      'managed_action_requested', 'managed_timer_scheduled',
                      'managed_timer_fired', 'managed_timer_canceled') THEN 'runtime'
        WHEN category IN ('contact', 'commanding', 'dashboard') THEN 'operations'
        WHEN category IN ('limits', 'data_source', 'source_credential') THEN 'health'
        WHEN category = 'comms' THEN 'transport'
        ELSE 'runtime'
      END
    $$
    """)
  end

  def down do
    execute("DROP FUNCTION workspace.timeline_category(text, text)")
    execute("DROP FUNCTION workspace.timeline_console_kind(text, text, text)")
  end
end
