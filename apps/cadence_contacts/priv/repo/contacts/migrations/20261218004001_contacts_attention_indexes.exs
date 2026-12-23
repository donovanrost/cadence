defmodule Cadence.Repo.Migrations.ContactsAttentionIndexes do
  @moduledoc """
  R40 (QA-2212, QA-2217): the Contacts attention sources and the pass review read by the marker
  that raises them, not by scanning every contact or pass result of the mission.

  Each partial index holds only the rows that carry the marker (an unsettled or replayed
  settlement, a start failure, a cancel failure, a pending report), so a read costs the open set
  and not the history. The predicates here are the ones the sources write
  (`ContactSettlementAttention`, `ContactStartAttention`, `ContactStartAttention.Unrealized`,
  `PassReleaseAttention`): the planner uses a partial index only when the query repeats its
  predicate.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX realized_contacts_unsettled_idx ON contacts.realized_contacts
      USING btree (organization_id, mission_id)
      WHERE ((metadata -> 'value' -> 'settlement' ->> 'state') = 'unsettled')
    """)

    execute("""
    CREATE INDEX realized_contacts_replayed_idx ON contacts.realized_contacts
      USING btree (organization_id, mission_id,
                   (left(metadata -> 'value' -> 'settlement' ->> 'replayed_at', 19)))
      WHERE ((metadata -> 'value' -> 'settlement' ->> 'replayed_at') IS NOT NULL)
    """)

    execute("""
    CREATE INDEX realized_contacts_start_failure_idx ON contacts.realized_contacts
      USING btree (organization_id, mission_id)
      WHERE ((metadata -> 'value' -> 'start_failure') IS NOT NULL)
    """)

    execute("""
    CREATE INDEX realized_contacts_start_open_idx ON contacts.realized_contacts
      USING btree (organization_id, mission_id)
      WHERE (jsonb_typeof(metadata -> 'value' -> 'start_failure') = 'object'
             AND NOT jsonb_exists(metadata -> 'value' -> 'start_failure', 'started_at')
             AND NOT jsonb_exists(metadata -> 'value' -> 'start_failure', 'realized_at')
             AND NOT jsonb_exists(metadata -> 'value' -> 'start_failure', 'acknowledged_at'))
    """)

    execute("""
    CREATE INDEX scheduled_contacts_start_failure_idx ON contacts.scheduled_contacts
      USING btree (organization_id, mission_id)
      WHERE ((metadata -> 'value' -> 'start_failure') IS NOT NULL)
    """)

    execute("""
    CREATE INDEX scheduled_contacts_start_open_idx ON contacts.scheduled_contacts
      USING btree (organization_id, mission_id)
      WHERE (jsonb_typeof(metadata -> 'value' -> 'start_failure') = 'object'
             AND NOT jsonb_exists(metadata -> 'value' -> 'start_failure', 'started_at')
             AND NOT jsonb_exists(metadata -> 'value' -> 'start_failure', 'realized_at')
             AND NOT jsonb_exists(metadata -> 'value' -> 'start_failure', 'acknowledged_at'))
    """)

    execute("""
    CREATE INDEX provider_reservations_cancel_failure_idx ON contacts.provider_reservations
      USING btree (organization_id, mission_id, ends_at)
      WHERE ((metadata -> 'value' -> 'cancel_failure') IS NOT NULL)
    """)

    # The review's freshness: the last report of one provider, and the providers owing reports.
    execute("""
    CREATE INDEX contact_pass_results_reported_idx ON contacts.contact_pass_results
      USING btree (organization_id, mission_id, provider_id, provider_reported_at)
    """)

    execute("""
    CREATE INDEX contact_pass_results_pending_idx ON contacts.contact_pass_results
      USING btree (organization_id, mission_id, provider_id)
      WHERE (outcome = 'pending_report')
    """)
  end

  def down do
    raise "Cadence migrations cannot be rolled back; run dev/stack reset"
  end
end
