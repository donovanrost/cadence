-- Invariants of the aged history. Every query returns ZERO rows when the history is consistent; a row
-- is one violation, labelled. Run: psql -v mission=<id> -v anchor='<utc>' -v history_end='<utc>'
-- -f dev/aged/invariants.sql  (dev/aged/run_invariants.sh counts the rows). The same queries run
-- against a scaling fixture's database with its own mission and window.

-- 1a. command request timing: requested <= enqueued <= attempted <= released
SELECT '1a timing' AS invariant, r.command_request_id
FROM commanding.command_requests r
JOIN commanding.command_queue_entries q USING (command_request_id)
LEFT JOIN commanding.command_release_attempts a USING (command_request_id)
WHERE r.mission_id = :'mission'
  AND (r.requested_at > q.enqueued_at
       OR a.attempted_at < q.enqueued_at
       OR a.released_at < a.attempted_at);

-- 1b. a release attempt happens inside the pass of the request's own spacecraft
SELECT '1b release inside pass' AS invariant, a.command_release_attempt_id
FROM commanding.command_release_attempts a
LEFT JOIN contacts.contact_pass_results p ON p.realized_contact_id = a.realized_contact_id
WHERE a.mission_id = :'mission'
  AND (p.provider_reservation_id IS NULL
       OR a.attempted_at < p.actual_aos OR a.attempted_at > p.actual_los
       OR (a.released_at IS NOT NULL AND a.released_at > p.actual_los)
       OR NOT EXISTS (SELECT 1 FROM contacts.realized_contacts c
                      WHERE c.realized_contact_id = a.realized_contact_id
                        AND a.source_endpoint_ref = ANY (c.source_endpoint_refs)));

-- 1c. request, queue entry and attempt agree on the end state
SELECT '1c state agreement' AS invariant, r.command_request_id, r.lifecycle_state, q.lifecycle_state
FROM commanding.command_requests r
JOIN commanding.command_queue_entries q USING (command_request_id)
WHERE r.mission_id = :'mission'
  AND NOT ((r.lifecycle_state, q.lifecycle_state) IN
           (('released', 'released'), ('queued', 'pending'), ('canceled', 'canceled'), ('approval_pending', 'pending'))
           AND (r.lifecycle_state <> 'released' OR EXISTS
                (SELECT 1 FROM commanding.command_release_attempts a
                 WHERE a.command_request_id = r.command_request_id AND a.lifecycle_state = 'released'))
           AND (r.lifecycle_state = 'released' OR NOT EXISTS
                (SELECT 1 FROM commanding.command_release_attempts a
                 WHERE a.command_request_id = r.command_request_id AND a.lifecycle_state = 'released')));

-- 1d. a satisfied request has no pending verifier; a matched verifier matched inside the pass after release
SELECT '1d verifiers' AS invariant, v.command_verifier_instance_id
FROM commanding.command_verifier_instances v
JOIN commanding.command_release_attempts a USING (command_release_attempt_id)
JOIN contacts.contact_pass_results p ON p.realized_contact_id = a.realized_contact_id
JOIN commanding.command_requests r ON r.command_request_id = v.command_request_id
WHERE v.mission_id = :'mission'
  AND ((r.verification_state = 'satisfied' AND v.lifecycle_state <> 'satisfied')
       OR (v.matched_at IS NOT NULL AND (v.matched_at < a.released_at OR v.matched_at > p.actual_los + interval '2 minutes')));

-- 2. the request's spacecraft was active (configured) when the request was made
SELECT '2 spacecraft active' AS invariant, r.command_request_id
FROM commanding.command_requests r
LEFT JOIN fleet.mission_source_endpoints e ON e.source_endpoint_id = r.source_endpoint_ref
LEFT JOIN fleet.mission_spacecraft s ON s.spacecraft_id = e.spacecraft_id
WHERE r.mission_id = :'mission'
  AND (s.spacecraft_id IS NULL OR s.inserted_at > r.requested_at OR s.lifecycle_state <> 'active');

-- 3a. contacts: every realized contact has its scheduled contact, reservation and pass result
SELECT '3a contact chain' AS invariant, c.realized_contact_id
FROM contacts.realized_contacts c
LEFT JOIN contacts.scheduled_contacts s ON s.scheduled_contact_id = c.scheduled_contact_id
LEFT JOIN contacts.provider_reservations v ON v.scheduled_contact_id = c.scheduled_contact_id
LEFT JOIN contacts.contact_pass_results p ON p.provider_reservation_id = v.provider_reservation_id
WHERE c.mission_id = :'mission'
  AND (s.scheduled_contact_id IS NULL OR v.provider_reservation_id IS NULL OR p.provider_reservation_id IS NULL
       OR abs(extract(epoch FROM (c.realized_at - s.starts_at))) > 20.5
       OR v.inserted_at >= s.starts_at OR p.closed_at < s.ends_at
       OR s.realized_contact_id IS DISTINCT FROM c.realized_contact_id);

-- 3b. a missed pass has no realized contact and a result that says so
SELECT '3b missed pass' AS invariant, p.provider_reservation_id
FROM contacts.contact_pass_results p
WHERE p.mission_id = :'mission'
  AND ((p.outcome = 'missed') <> (p.realized_contact_id IS NULL)
       OR (p.outcome = 'missed' AND p.actual_aos IS NOT NULL));

-- 4. an observation's source evidence lies in a realized contact: limit events and alarm episodes
--    point at samples inside the pass (the QuestDB side is checked by invariants_questdb.py)
SELECT '4 limit event inside pass' AS invariant, e.limit_event_id
FROM telemetry.telemetry_limit_events e
WHERE e.mission_id = :'mission'
  AND NOT EXISTS (SELECT 1 FROM contacts.contact_pass_results p JOIN fleet.mission_source_endpoints s
                    ON s.spacecraft_id = p.spacecraft_id AND s.mission_id = p.mission_id
                  WHERE p.spacecraft_id = e.spacecraft_id
                    AND e.generation_time BETWEEN p.actual_aos AND p.actual_los);

-- 5. alarms: opened by a violating limit event; a cleared episode has a later clear and no open event
SELECT '5 episode evidence' AS invariant, a.episode_id
FROM telemetry.alarm_episodes a
WHERE a.mission_id = :'mission'
  AND (NOT EXISTS (SELECT 1 FROM telemetry.telemetry_limit_events e
                   WHERE e.sample_id = a.opened_by_ref AND e.violation AND e.generation_time = a.opened_at)
       OR (a.state = 'cleared' AND (a.cleared_at <= a.opened_at
             OR NOT EXISTS (SELECT 1 FROM telemetry.alarm_episode_events ev WHERE ev.episode_id = a.episode_id AND ev.kind = 'cleared')))
       OR (a.state = 'active' AND (a.cleared_at IS NOT NULL
             OR EXISTS (SELECT 1 FROM telemetry.alarm_episode_events ev WHERE ev.episode_id = a.episode_id AND ev.kind = 'cleared'))));

-- 6. the product's mission_events rebuild saw every source row it projects (contact actions, limit
--    violations); the contact intervals are read by the timeline from operational_events directly
SELECT '6 mission events vs sources' AS invariant, source, expected, actual
FROM (SELECT 'contact_action' AS source,
             (SELECT count(*) FROM contacts.contact_actions WHERE mission_id = :'mission') AS expected,
             (SELECT count(*) FROM workspace.mission_events WHERE mission_id = :'mission' AND source_record_kind = 'contact_action') AS actual
      UNION ALL
      SELECT 'limit_event',
             (SELECT count(*) FROM telemetry.telemetry_limit_events WHERE mission_id = :'mission' AND violation),
             (SELECT count(*) FROM workspace.mission_events WHERE mission_id = :'mission' AND source_record_kind = 'limit_event')) x
WHERE expected <> actual;

-- 7. windows: no history timestamp after the history end, none before the anchor
SELECT '7 window' AS invariant, t AS table_name, lo, hi
FROM (SELECT 'scheduled_contacts' AS t, min(starts_at) AS lo, max(ends_at) AS hi FROM contacts.scheduled_contacts WHERE mission_id = :'mission'
      UNION ALL SELECT 'requests', min(requested_at), max(updated_at) FROM commanding.command_requests WHERE mission_id = :'mission'
      UNION ALL SELECT 'limit_events', min(generation_time), max(receipt_time) FROM telemetry.telemetry_limit_events WHERE mission_id = :'mission'
      UNION ALL SELECT 'operational_events', min(occurred_at), max(recorded_at) FROM platform.operational_events
        WHERE mission_id = :'mission' AND metadata_document -> 'value' ->> 'aged' = 'true') w
WHERE lo < :'anchor'::timestamp OR hi > :'history_end'::timestamp + interval '10 minutes';

-- 8a. tier 2, planning: an execution item books a reservation whose opportunity is the snapshot's, for
--     the spacecraft the search routed, inside the requirement's window
SELECT '8a plan item' AS invariant, i.contact_plan_execution_item_id
FROM contact_planning.contact_plan_execution_items i
JOIN contact_planning.contact_opportunity_snapshots s USING (contact_opportunity_snapshot_id)
JOIN contact_planning.contact_planning_searches se ON se.contact_planning_search_id = s.contact_planning_search_id
JOIN contact_planning.contact_requirement_versions v
  ON v.contact_requirement_id = s.contact_requirement_id AND v.version = s.contact_requirement_version
LEFT JOIN contacts.provider_reservations r ON r.provider_reservation_id = i.provider_reservation_id
WHERE i.mission_id = :'mission'
  AND (r.provider_reservation_id IS NULL
       OR r.provider_opportunity_ref <> s.provider_opportunity_ref
       OR r.spacecraft_id <> v.spacecraft_id
       OR se.route_binding_document -> 'value' ->> 'spacecraft_id' <> r.spacecraft_id
       OR s.starts_at < v.earliest_start OR s.ends_at > v.latest_end
       OR r.starts_at <> s.starts_at OR r.ends_at <> s.ends_at);

-- 8b. a plan's version lists exactly the snapshots, requirements and runs its refs and items name,
--     one pass per spacecraft, all in one 6 h window, and no two plans share a window
SELECT '8b plan shape' AS invariant, p.contact_plan_id
FROM contact_planning.contact_plans p
JOIN contact_planning.contact_plan_versions v
  ON v.contact_plan_id = p.contact_plan_id AND v.version = p.current_version
WHERE p.mission_id = :'mission' AND p.created_by <> 'cadence'
  AND (cardinality(v.selected_snapshot_ids) <>
         (SELECT count(*) FROM contact_planning.contact_plan_opportunity_refs o
          WHERE o.contact_plan_id = p.contact_plan_id AND o.disposition = 'selected')
       OR cardinality(v.selected_snapshot_ids) <>
         (SELECT count(*) FROM contact_planning.contact_plan_requirement_refs q WHERE q.contact_plan_id = p.contact_plan_id)
       OR cardinality(v.selected_snapshot_ids) <>
         (SELECT count(*) FROM contact_planning.contact_plan_run_refs q WHERE q.contact_plan_id = p.contact_plan_id)
       OR cardinality(v.selected_snapshot_ids) <>
         (SELECT count(*) FROM contact_planning.contact_plan_execution_items q WHERE q.contact_plan_id = p.contact_plan_id)
       OR (SELECT count(DISTINCT date_trunc('day', s.starts_at) + floor(extract(hour FROM s.starts_at) / 6) * interval '6 hours')
           FROM contact_planning.contact_plan_opportunity_refs o
           JOIN contact_planning.contact_opportunity_snapshots s USING (contact_opportunity_snapshot_id)
           WHERE o.contact_plan_id = p.contact_plan_id) > 1);

SELECT '8c plan window shared' AS invariant, w.window_start, count(*)
FROM (SELECT p.contact_plan_id,
             (SELECT min(date_trunc('day', s.starts_at) + floor(extract(hour FROM s.starts_at) / 6) * interval '6 hours')
              FROM contact_planning.contact_plan_opportunity_refs o
              JOIN contact_planning.contact_opportunity_snapshots s USING (contact_opportunity_snapshot_id)
              WHERE o.contact_plan_id = p.contact_plan_id) AS window_start
      FROM contact_planning.contact_plans p
      WHERE p.mission_id = :'mission' AND p.created_by <> 'cadence' AND p.created_by NOT LIKE 'user_environment%') w
GROUP BY w.window_start HAVING count(*) > 1;

-- 8e. the totals stored with a plan version (R59) are the totals of its selected and locked passes
SELECT '8e plan version pass totals' AS invariant, v.contact_plan_id, v.version
FROM contact_planning.contact_plan_versions v
JOIN LATERAL (
  SELECT count(*) AS passes, min(s.starts_at) AS starts_at, max(s.ends_at) AS ends_at,
         coalesce(sum(floor(extract(epoch FROM s.ends_at - s.starts_at)))::bigint, 0) AS seconds
  FROM contact_planning.contact_plan_opportunity_refs o
  JOIN contact_planning.contact_opportunity_snapshots s USING (contact_opportunity_snapshot_id)
  WHERE o.contact_plan_id = v.contact_plan_id AND o.contact_plan_version = v.version
    AND o.disposition IN ('selected', 'locked')) t ON true
WHERE v.mission_id = :'mission'
  AND (v.pass_count <> t.passes OR v.passes_start_at IS DISTINCT FROM t.starts_at
       OR v.passes_end_at IS DISTINCT FROM t.ends_at OR v.pass_seconds <> t.seconds);

-- 8d. causes before effects: requirement <= run <= snapshot <= plan <= submission <= approval <= items
SELECT '8d plan timing' AS invariant, p.contact_plan_id
FROM contact_planning.contact_plans p
JOIN contact_planning.contact_plan_versions v ON v.contact_plan_id = p.contact_plan_id AND v.version = 1
JOIN contact_planning.contact_plan_submissions su ON su.contact_plan_id = p.contact_plan_id
JOIN contact_planning.contact_plan_approvals a ON a.contact_plan_id = p.contact_plan_id
WHERE p.mission_id = :'mission'
  AND (v.created_at > su.submitted_at OR su.submitted_at > a.decided_at
       OR p.approved_at <> a.decided_at OR p.approved_by <> a.actor_id OR a.actor_id = ANY (a.separated_from)
       OR EXISTS (SELECT 1 FROM contact_planning.contact_plan_execution_items i
                  WHERE i.contact_plan_id = p.contact_plan_id AND (i.started_at < a.decided_at OR i.completed_at < i.started_at))
       OR EXISTS (SELECT 1 FROM contact_planning.contact_plan_opportunity_refs o
                  JOIN contact_planning.contact_opportunity_snapshots s USING (contact_opportunity_snapshot_id)
                  JOIN contact_planning.contact_planning_runs r ON r.contact_planning_run_id = s.contact_planning_run_id
                  JOIN contact_planning.contact_requirement_versions q
                    ON q.contact_requirement_id = s.contact_requirement_id AND q.version = s.contact_requirement_version
                  WHERE o.contact_plan_id = p.contact_plan_id
                    AND (q.created_at > r.started_at OR r.completed_at > s.captured_at OR s.captured_at > v.created_at)));

-- 8e. the planner's requirements are closed when their window is over and active while it is not
SELECT '8e requirement state' AS invariant, r.contact_requirement_id, r.lifecycle_state
FROM contact_planning.contact_requirements r
JOIN contact_planning.contact_requirement_versions v
  ON v.contact_requirement_id = r.contact_requirement_id AND v.version = r.current_version
WHERE r.mission_id = :'mission' AND r.created_by = 'cadence'
  AND r.lifecycle_state <> CASE WHEN v.latest_end <= :'history_end'::timestamp THEN 'closed' ELSE 'active' END;

-- 9a. a provider change belongs to a moved booking: a flown one has its `contact_window_moved` action, revision 2,
--     decided by the vocabulary's rules, its approval agrees, and its evidence exists
SELECT '9a provider change' AS invariant, c.provider_reservation_change_id
FROM contacts.provider_reservation_changes c
JOIN contacts.provider_reservations r USING (provider_reservation_id)
LEFT JOIN contacts.provider_change_approvals a USING (provider_reservation_change_id)
WHERE c.mission_id = :'mission'
  AND (r.provider_revision <> c.provider_revision OR c.from_provider_revision <> 1
       OR (r.lifecycle_state <> 'failed' AND NOT EXISTS
             (SELECT 1 FROM contacts.contact_actions x
              WHERE x.scheduled_contact_id = r.scheduled_contact_id AND x.action_kind = 'contact_window_moved'))
       OR NOT EXISTS (SELECT 1 FROM ground_network.provider_evidence e WHERE e.provider_evidence_id = c.provider_evidence_id)
       OR (c.lifecycle_state IN ('approved', 'rejected', 'acknowledged') AND (a.decision IS DISTINCT FROM c.lifecycle_state
            OR a.decided_at <> c.decided_at OR a.actor_user_id <> c.decided_by OR a.proposal_hash <> c.proposal_hash))
       OR (c.lifecycle_state NOT IN ('approved', 'rejected', 'acknowledged') AND a.provider_change_approval_id IS NOT NULL)
       OR (c.decided_at IS NOT NULL AND c.decided_at < c.inserted_at));

SELECT '9b moved without change' AS invariant, x.contact_action_id
FROM contacts.contact_actions x
WHERE x.mission_id = :'mission' AND x.action_kind = 'contact_window_moved'
  AND NOT EXISTS (SELECT 1 FROM contacts.provider_reservation_changes c
                  JOIN contacts.provider_reservations r USING (provider_reservation_id)
                  WHERE r.scheduled_contact_id = x.scheduled_contact_id);

-- 9c. provider events: a reservation has its confirmed and completed event (and a revised one when it
--     has a change), every entry's evidence is the same bytes, and the booking it names exists
SELECT '9c provider events' AS invariant, r.provider_reservation_id
FROM contacts.provider_reservations r
LEFT JOIN (SELECT provider_reservation_id, count(*) AS n FROM ground_network.provider_event_inbox
           GROUP BY provider_reservation_id) i USING (provider_reservation_id)
LEFT JOIN (SELECT provider_reservation_id, count(*) AS n FROM contacts.provider_reservation_changes
           GROUP BY provider_reservation_id) c USING (provider_reservation_id)
WHERE r.mission_id = :'mission' AND r.metadata -> 'value' ->> 'aged' = 'true'
  AND coalesce(i.n, 0) <> 2 + coalesce(c.n, 0);

-- 9d. the aged history's inbox rows (those of an aged reservation, as 9c): evidence exists with the same bytes,
--     every entry is processed, and the clock runs forward
SELECT '9d inbox evidence' AS invariant, i.provider_event_inbox_id
FROM ground_network.provider_event_inbox i
JOIN contacts.provider_reservations r USING (provider_reservation_id)
LEFT JOIN ground_network.provider_evidence e USING (provider_evidence_id)
WHERE i.mission_id = :'mission' AND r.metadata -> 'value' ->> 'aged' = 'true'
  AND (e.provider_evidence_id IS NULL OR e.content_sha256 <> i.content_sha256 OR e.document <> i.payload_document -> 'value'
       OR i.processing_state <> 'processed' OR i.processed_at < i.received_at OR i.received_at < i.provider_occurred_at);

-- 9e. every other inbox row (the live fixture's, which may still be in flight or differ in document) still has
--     its evidence, with the same bytes, and its clock runs forward
SELECT '9e live inbox evidence' AS invariant, i.provider_event_inbox_id
FROM ground_network.provider_event_inbox i
LEFT JOIN contacts.provider_reservations r USING (provider_reservation_id)
LEFT JOIN ground_network.provider_evidence e USING (provider_evidence_id)
WHERE i.mission_id = :'mission' AND coalesce(r.metadata -> 'value' ->> 'aged', 'false') <> 'true'
  AND (e.provider_evidence_id IS NULL OR e.content_sha256 <> i.content_sha256
       OR (i.processed_at IS NOT NULL AND i.processed_at < i.received_at) OR i.received_at < i.provider_occurred_at);

-- 10a. configuration ledger: revisions are contiguous from 1 to the head's, entry_count is the entries,
--      time rises with the number, and every change set's revision is its own
SELECT '10a ledger' AS invariant, h.mission_id, h.revision_number AS head, x.max_number, x.revisions
FROM fleet.mission_config_heads h
JOIN (SELECT mission_id, max(revision_number) AS max_number, count(*) AS revisions
      FROM fleet.mission_config_revisions GROUP BY mission_id) x USING (mission_id)
WHERE h.mission_id = :'mission' AND (h.revision_number <> x.max_number OR x.revisions <> x.max_number);

SELECT '10b revision entries' AS invariant, r.revision_number
FROM fleet.mission_config_revisions r
WHERE r.mission_id = :'mission'
  AND (r.entry_count <> (SELECT count(*) FROM fleet.mission_config_revision_entries e WHERE e.revision_id = r.revision_id)
       OR EXISTS (SELECT 1 FROM fleet.mission_config_revisions p
                  WHERE p.mission_id = r.mission_id AND p.revision_number = r.revision_number - 1 AND p.applied_at > r.applied_at));

SELECT '10c change set' AS invariant, s.change_set_id
FROM fleet.mission_config_change_sets s
WHERE s.mission_id = :'mission' AND s.applied_revision_number >= 5
  AND (NOT EXISTS (SELECT 1 FROM fleet.mission_config_revisions r
                   WHERE r.mission_id = s.mission_id AND r.revision_number = s.applied_revision_number AND r.change_set_id = s.change_set_id)
       OR (SELECT count(*) FROM fleet.mission_config_reviews v WHERE v.change_set_id = s.change_set_id AND v.decision = 'approved') <> 1
       OR EXISTS (SELECT 1 FROM fleet.mission_config_reviews v WHERE v.change_set_id = s.change_set_id
                  AND (v.actor ->> 'id' = s.opened_by ->> 'id' OR v.decided_at > s.closed_at OR v.decided_at < s.submitted_at))
       OR (SELECT count(*) FROM fleet.mission_config_ops o WHERE o.change_set_id = s.change_set_id)
          <> (SELECT entry_count FROM fleet.mission_config_revisions r WHERE r.change_set_id = s.change_set_id));

-- 10d. activations: one decision and one succeeded execution each, in order
SELECT '10d activation' AS invariant, q.activation_request_id
FROM fleet.activation_requests q
WHERE q.mission_id = :'mission' AND q.metadata -> 'value' ->> 'aged' = 'true'
  AND ((SELECT count(*) FROM fleet.activation_decisions d WHERE d.activation_request_id = q.activation_request_id AND d.decision = 'approved') <> 1
       OR NOT EXISTS (SELECT 1 FROM fleet.activation_executions e
                      JOIN fleet.activation_decisions d ON d.activation_request_id = e.activation_request_id
                      WHERE e.activation_request_id = q.activation_request_id AND e.status = 'succeeded'
                        AND d.decided_at <= e.started_at AND e.started_at <= e.completed_at AND q.requested_at <= d.decided_at));

-- 11a. group history: every group has its submission at its request time; a decided group has one GO
--      and one approval per member; a group with a `completed` event has no member still waiting
SELECT '11a group events' AS invariant, g.command_group_id
FROM commanding.command_groups g
WHERE g.mission_id = :'mission'
  AND (NOT EXISTS (SELECT 1 FROM commanding.command_group_events e
                   WHERE e.command_group_id = g.command_group_id AND e.kind = 'submitted' AND e.at = g.requested_at)
       OR (g.decided_at IS NOT NULL AND
           ((SELECT count(*) FROM commanding.command_group_events e WHERE e.command_group_id = g.command_group_id AND e.kind = 'approved' AND e.at = g.decided_at) <> 1
            OR (SELECT count(*) FROM commanding.command_approvals a
                JOIN commanding.command_requests r USING (command_request_id)
                WHERE r.command_group_id = g.command_group_id) <> g.member_count))
       OR (g.decided_at IS NULL AND EXISTS (SELECT 1 FROM commanding.command_approvals a
                                            JOIN commanding.command_requests r USING (command_request_id)
                                            WHERE r.command_group_id = g.command_group_id))
       OR (EXISTS (SELECT 1 FROM commanding.command_group_events e WHERE e.command_group_id = g.command_group_id AND e.kind = 'completed')
           AND EXISTS (SELECT 1 FROM commanding.command_requests r WHERE r.command_group_id = g.command_group_id
                       AND r.lifecycle_state IN ('queued', 'approval_pending'))));

-- 11b. one member_failed per member whose verification failed, none otherwise
SELECT '11b member failures' AS invariant, r.command_request_id
FROM commanding.command_requests r
WHERE r.mission_id = :'mission' AND r.command_group_id IS NOT NULL
  AND (r.verification_state IN ('failed', 'timed_out')) <>
      EXISTS (SELECT 1 FROM commanding.command_group_events e
              WHERE e.event_id = 'command_group_event_member_failed_' || r.command_request_id);

-- 12a. the organization audit names no command group that is gone (QA-MS3c03): the audit table is a
--      read model the reset filled before the build truncated the groups, so its rows must be
--      cleared with them; an entry that links a missing group opens a page that answers 404
SELECT '12a audit group target' AS invariant, e.entry_key, e.target ->> 'id'
FROM workspace.organization_audit_entries e
WHERE e.target ->> 'kind' = 'command_group'
  AND NOT EXISTS (SELECT 1 FROM commanding.command_groups g WHERE g.command_group_id = e.target ->> 'id');
