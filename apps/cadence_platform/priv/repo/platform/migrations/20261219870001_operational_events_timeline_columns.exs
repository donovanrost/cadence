defmodule Cadence.Repo.Migrations.OperationalEventsTimelineColumns do
  @moduledoc """
  R87 (QA-4502, DEC-R87-1): the event log finds one spacecraft's operational events by an index
  probe. The spacecraft and source endpoints of an event live in its JSON documents; stored
  generated columns name them once (the writer is unchanged), and the indexes lead with the time
  expression the timeline orders by (`COALESCE(effective_at, occurred_at)`, as `timeline_at`).

    * `timeline_at`: the timeline's time axis.
    * `stamped_spacecraft_id`: the spacecraft the event is stamped with (scope, payload, current).
    * `stamped_endpoint_ref`: the one source endpoint it names.
    * `stamped_endpoint_refs`: the source endpoints it lists (scope and payload arrays together).

  The table is rewritten once (dev data, no concurrent build).
  """
  use Ecto.Migration

  def up do
    execute("""
    ALTER TABLE platform.operational_events
      ADD COLUMN timeline_at timestamp without time zone
        GENERATED ALWAYS AS (COALESCE(effective_at, occurred_at)) STORED,
      ADD COLUMN stamped_spacecraft_id character varying(255) COLLATE "C"
        GENERATED ALWAYS AS (COALESCE(
          scope_document #>> '{value,spacecraft_id}',
          payload_document #>> '{value,spacecraft_id}',
          current_document #>> '{value,spacecraft_id}')) STORED,
      ADD COLUMN stamped_endpoint_ref character varying(255) COLLATE "C"
        GENERATED ALWAYS AS (COALESCE(
          scope_document #>> '{value,source_endpoint_ref}',
          payload_document #>> '{value,source_endpoint_ref}',
          current_document #>> '{value,source_endpoint_ref}',
          payload_document #>> '{value,partition_value}')) STORED,
      ADD COLUMN stamped_endpoint_refs jsonb
        GENERATED ALWAYS AS (
          COALESCE(scope_document #> '{value,source_endpoint_refs}', '[]'::jsonb) ||
          COALESCE(payload_document #> '{value,source_endpoint_refs}', '[]'::jsonb)) STORED
    """)

    execute("""
    CREATE INDEX operational_events_timeline_idx ON platform.operational_events
      (organization_id, mission_id, timeline_at DESC, event_id DESC)
    """)

    execute("""
    CREATE INDEX operational_events_spacecraft_timeline_idx ON platform.operational_events
      (organization_id, mission_id, stamped_spacecraft_id, timeline_at DESC, event_id DESC)
    """)

    execute("""
    CREATE INDEX operational_events_endpoint_timeline_idx ON platform.operational_events
      (organization_id, mission_id, stamped_endpoint_ref, timeline_at DESC, event_id DESC)
      WHERE stamped_spacecraft_id IS NULL
    """)

    execute("""
    CREATE INDEX operational_events_endpoint_refs_idx ON platform.operational_events
      USING gin (stamped_endpoint_refs) WHERE stamped_spacecraft_id IS NULL
    """)
  end

  def down do
    execute("DROP INDEX platform.operational_events_endpoint_refs_idx")
    execute("DROP INDEX platform.operational_events_endpoint_timeline_idx")
    execute("DROP INDEX platform.operational_events_spacecraft_timeline_idx")
    execute("DROP INDEX platform.operational_events_timeline_idx")

    execute("""
    ALTER TABLE platform.operational_events
      DROP COLUMN stamped_endpoint_refs, DROP COLUMN stamped_endpoint_ref,
      DROP COLUMN stamped_spacecraft_id, DROP COLUMN timeline_at
    """)
  end
end
