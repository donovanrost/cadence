defmodule Cadence.Commanding.Queue.OpenRequests do
  @moduledoc """
  The mission's command counts, in SQL (QA-14102): how many requests are queued, release
  pending, in flight, failed or uncertain, without reading the requests.

  One statement. Its candidates are the requests that can be in a live state now (queued, an
  entry or release waiting, a verification pending: the open-state partial indexes) and the
  requests with any row touched since `failed_since` (the time indexes); a settled request
  outside the window is in neither, so the cost follows the live work and the window, never the
  history. Each candidate's request is read by key (a lateral probe, not a join the planner may turn
  into a scan of the mission's every request). For each candidate it takes the latest queue entry, the latest release attempt and the
  verifiers' states, classifies it by `Cadence.Commanding.Commands`'s rule (the same precedence,
  as a `CASE`), and counts by status. A failed or uncertain request counts only when its last
  transition (the latest of the times `Commands` takes `occurred_at` from) is inside the window.

  A verification whose window has passed is not in flight: a request whose pending verifiers all
  have a `timeout_at` at or before `now` reads as timed out, whether or not the scheduler has
  written it yet.

  `failed_since/3` names the failures inside a window (the action queue's issues read them).
  """

  import Ecto.Query

  alias Cadence.Commanding.Queue.{
    CommandQueueEntryRow,
    CommandReleaseAttemptRow,
    CommandRequestRow,
    CommandVerifierInstanceRow
  }

  alias Cadence.Platform.Repo

  @failed_verification ["failed", "timed_out"]
  @failed_attempt ["release_failed", "release_uncertain"]

  @counts_sql """
  WITH recent AS (
    SELECT command_request_id FROM commanding.command_requests
     WHERE organization_id = $1 AND mission_id = $2 AND requested_at >= $3
    UNION
    SELECT command_request_id FROM commanding.command_queue_entries
     WHERE organization_id = $1 AND mission_id = $2 AND enqueued_at >= $3
    UNION
    SELECT command_request_id FROM commanding.command_release_attempts
     WHERE organization_id = $1 AND mission_id = $2 AND attempted_at >= $3
    UNION
    SELECT command_request_id FROM commanding.command_release_attempts
     WHERE organization_id = $1 AND mission_id = $2 AND released_at >= $3
    UNION
    SELECT command_request_id FROM commanding.command_verifier_instances
     WHERE organization_id = $1 AND mission_id = $2 AND matched_at >= $3
    UNION
    SELECT command_request_id FROM commanding.command_verifier_instances
     WHERE organization_id = $1 AND mission_id = $2 AND timeout_at >= $3
  ),
  live AS (
    SELECT command_request_id FROM commanding.command_requests
     WHERE organization_id = $1 AND mission_id = $2
       AND (lifecycle_state = 'queued' OR verification_state = 'pending')
    UNION
    SELECT command_request_id FROM commanding.command_queue_entries
     WHERE organization_id = $1 AND mission_id = $2
       AND lifecycle_state IN ('pending', 'release_pending')
    UNION
    SELECT command_request_id FROM commanding.command_release_attempts
     WHERE organization_id = $1 AND mission_id = $2
       AND (lifecycle_state = 'release_pending' OR verification_state = 'pending')
    UNION
    SELECT command_request_id FROM commanding.command_verifier_instances
     WHERE organization_id = $1 AND mission_id = $2 AND lifecycle_state = 'pending'
  ),
  facts AS (
    SELECT r.lifecycle_state AS request_state, r.verification_state AS request_verification,
           e.lifecycle_state AS entry_state, a.lifecycle_state AS attempt_state,
           a.verification_state AS attempt_verification,
           COALESCE(v.failed, false) AS verifier_failed,
           COALESCE(v.pending_any, false) AS verifier_pending,
           COALESCE(v.pending_any, false) AND NOT COALESCE(v.pending_live, false) AS overdue,
           GREATEST(r.requested_at, e.enqueued_at, a.attempted_at, a.released_at, v.latest_at)
             AS occurred_at
      FROM (SELECT command_request_id FROM recent UNION SELECT command_request_id FROM live) c
      JOIN LATERAL (
        SELECT r.command_request_id, r.lifecycle_state, r.verification_state, r.requested_at
          FROM commanding.command_requests r
         WHERE r.organization_id = $1 AND r.mission_id = $2
           AND r.command_request_id = c.command_request_id
         LIMIT 1) r ON true
      LEFT JOIN LATERAL (
        SELECT e.lifecycle_state, e.enqueued_at
          FROM commanding.command_queue_entries e
         WHERE e.organization_id = $1 AND e.mission_id = $2
           AND e.command_request_id = r.command_request_id
         ORDER BY e.queue_lane_key DESC, e.priority DESC, e.queue_sequence DESC,
                  e.command_queue_entry_id DESC
         LIMIT 1) e ON true
      LEFT JOIN LATERAL (
        SELECT a.lifecycle_state, a.verification_state, a.attempted_at, a.released_at
          FROM commanding.command_release_attempts a
         WHERE a.organization_id = $1 AND a.mission_id = $2
           AND a.command_request_id = r.command_request_id
         ORDER BY a.attempted_at DESC, a.command_release_attempt_id DESC
         LIMIT 1) a ON true
      LEFT JOIN LATERAL (
        SELECT bool_or(v.lifecycle_state IN ('failed', 'timed_out')) AS failed,
               bool_or(v.lifecycle_state = 'pending') AS pending_any,
               bool_or(v.lifecycle_state = 'pending'
                       AND (v.timeout_at IS NULL OR v.timeout_at > $4)) AS pending_live,
               max(GREATEST(v.matched_at, v.timeout_at)) AS latest_at
          FROM commanding.command_verifier_instances v
         WHERE v.organization_id = $1 AND v.mission_id = $2
           AND v.command_request_id = r.command_request_id) v ON true
  ),
  classified AS (
    SELECT occurred_at,
           CASE
             WHEN request_verification IN ('failed', 'timed_out')
                  OR attempt_verification IN ('failed', 'timed_out')
                  OR verifier_failed OR overdue THEN 'failed'
             WHEN attempt_state = 'release_uncertain' THEN 'indeterminate'
             WHEN attempt_state = 'release_failed' THEN 'failed'
             WHEN attempt_state = 'release_pending' THEN 'release_pending'
             WHEN entry_state = 'release_pending' THEN 'release_pending'
             WHEN attempt_state = 'released'
                  AND (request_verification = 'pending' OR attempt_verification = 'pending'
                       OR verifier_pending) THEN 'in_flight'
             WHEN attempt_state = 'released' THEN 'released'
             WHEN entry_state = 'pending' THEN 'queued'
             WHEN request_state = 'queued' THEN 'queued'
           END AS status
      FROM facts
  )
  SELECT status, count(*)
    FROM classified
   WHERE status IN ('queued', 'release_pending', 'in_flight')
      OR (status IN ('failed', 'indeterminate') AND occurred_at >= $3)
   GROUP BY status
  """

  @doc """
  The mission's counts by status (`:queued`, `:release_pending`, `:in_flight`, `:failed`,
  `:indeterminate`; a status with none is absent), read in one statement. `:failed` and
  `:indeterminate` only for the requests whose last transition is at or after `since`; `now`
  is the time a verification window is judged against.
  """
  @spec counts(binary(), binary(), DateTime.t(), DateTime.t()) :: %{atom() => non_neg_integer()}
  def counts(org, mission, %DateTime{} = now, %DateTime{} = since) do
    %{rows: rows} =
      Repo.query!(@counts_sql, [
        org,
        mission,
        DateTime.to_naive(since),
        DateTime.to_naive(now)
      ])

    Map.new(rows, fn [status, count] -> {String.to_existing_atom(status), count} end)
  end

  @doc """
  Ids of the requests that can be `failed` or `indeterminate` with a transition at or after
  `since`: the failure list's window, read from the rows' own times.
  """
  @spec failed_since(binary(), binary(), DateTime.t()) :: [binary()]
  def failed_since(org, mission, %DateTime{} = since) do
    recent = recent_ids(org, mission, since)

    from(f in subquery(failed_ids(org, mission)),
      where: f.command_request_id in subquery(recent),
      select: f.command_request_id
    )
    |> Repo.all()
  end

  defp failed_ids(org, mission) do
    requests =
      from(r in CommandRequestRow,
        where:
          r.organization_id == ^org and r.mission_id == ^mission and
            r.verification_state in @failed_verification,
        select: r.command_request_id
      )

    attempts =
      from(a in CommandReleaseAttemptRow,
        where:
          a.organization_id == ^org and a.mission_id == ^mission and
            (a.lifecycle_state in @failed_attempt or a.verification_state in @failed_verification),
        select: a.command_request_id
      )

    verifiers =
      from(v in CommandVerifierInstanceRow,
        where:
          v.organization_id == ^org and v.mission_id == ^mission and
            v.lifecycle_state in @failed_verification,
        select: v.command_request_id
      )

    requests |> union(^attempts) |> union(^verifiers)
  end

  # The times `Commands` takes a row's `occurred_at` from.
  defp recent_ids(org, mission, since) do
    org
    |> recent_requests(mission, since)
    |> union(^recent_entries(org, mission, since))
    |> union(^recent_attempts(org, mission, since))
    |> union(^recent_verifiers(org, mission, since))
  end

  defp recent_requests(org, mission, since) do
    from(r in CommandRequestRow,
      where: r.organization_id == ^org and r.mission_id == ^mission and r.requested_at >= ^since,
      select: r.command_request_id
    )
  end

  defp recent_entries(org, mission, since) do
    from(e in CommandQueueEntryRow,
      where: e.organization_id == ^org and e.mission_id == ^mission and e.enqueued_at >= ^since,
      select: e.command_request_id
    )
  end

  defp recent_attempts(org, mission, since) do
    from(a in CommandReleaseAttemptRow,
      where:
        a.organization_id == ^org and a.mission_id == ^mission and
          (a.attempted_at >= ^since or a.released_at >= ^since),
      select: a.command_request_id
    )
  end

  defp recent_verifiers(org, mission, since) do
    from(v in CommandVerifierInstanceRow,
      where:
        v.organization_id == ^org and v.mission_id == ^mission and
          (v.matched_at >= ^since or v.timeout_at >= ^since),
      select: v.command_request_id
    )
  end
end
