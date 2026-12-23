defmodule Cadence.Commanding.CommandGroupViews.MemberStages do
  @moduledoc """
  A command group's delivery stages, counted and paged in SQL (R38, QA-2205/2207): the progress of
  every queued group on a list page, a group's targets filtered and paged by stage, and the members
  still waiting for their contact, each one statement however many members the groups have.

  The member stage is the one `Cadence.Commanding.Commands` and `CommandGroupViews.Members` derive
  per member (`command_status/4` and `row_stage/1`), written once as a `CASE` over the request, its
  latest release attempt, its latest queue entry and its verifier instances. The two must agree:
  `command_group_stages_test.exs` holds the SQL stage to the per-member projection for every state
  mix, so a change to either shows there. A target's stage is the stage of its first unfinished
  member, or of its last member when all are finished; a target with no members is `excluded`.

  The statements read the members' rows inside the database and return counts, or one row per
  target of the page asked for, never the members.
  """

  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Platform.Repo

  # Final member stages. `indeterminate` (an uncertain release) isn't: an operator must resolve
  # it, so its group isn't finished (and gets no `completed` event, DECISIONS #51).
  @finished ~w(verified no_verifier verify_failed release_failed canceled rejected excluded)a
  # Member stages that mean the member went out (`Expiry`).
  @sent ~w(radiating executed indeterminate verified no_verifier verify_failed)a
  # What "Needs you" lists on a target (a target also needs you while its lane is held).
  @needs_you ~w(verify_failed release_failed indeterminate)

  @doc "Stages at which a member (and so a target) is done."
  @spec finished() :: [atom()]
  def finished, do: @finished

  @doc "Stages of a target that need an operator, besides a held lane."
  @spec needs_you() :: [binary()]
  def needs_you, do: @needs_you

  @type progress :: %{
          progress: %{atom() => pos_integer()},
          finished: boolean(),
          expired: non_neg_integer(),
          sent: non_neg_integer()
        }

  @doc """
  The delivery progress of `groups`, `%{group_id => progress}`: the targets counted by stage,
  whether every target is at a final stage, and for the expiry summary how many members ended
  `expired` and how many were sent.
  """
  @spec progress(binary(), binary(), [CommandGroup.t()]) :: %{binary() => progress()}
  def progress(_org, _mission, []), do: %{}

  def progress(org, mission, groups) do
    {ex_groups, ex_indexes} = excluded_pairs(groups)

    rows =
      query(
        """
        WITH #{member_cte()}, #{tstage_cte()}
        SELECT group_id, 'target' AS kind, stage, count(*)::int AS n FROM tstage GROUP BY group_id, stage
        UNION ALL
        SELECT group_id, 'expired', NULL, (count(*) FILTER (WHERE expired))::int FROM member GROUP BY group_id
        UNION ALL
        SELECT group_id, 'sent', NULL, (count(*) FILTER (WHERE stage = ANY(#{sql_list(@sent)})))::int FROM member GROUP BY group_id
        """,
        [org, mission, Enum.map(groups, & &1.command_group_id), ex_groups, ex_indexes, nil]
      )

    by_group = Enum.group_by(rows, &hd/1)

    Map.new(groups, fn group ->
      {group.command_group_id, fold(group, Map.get(by_group, group.command_group_id, []))}
    end)
  end

  @doc """
  The ids of the mission's groups with a member that is not at a final stage, so whose `progress`
  says `finished: false`. A target is unfinished exactly when one of its members is, and a member
  that is not at a final stage is an open request (queued, releasing, in flight or uncertain), so
  only the open requests are read, however long the mission's history. A queued group is
  `finished` when its id is not here.

  A group still waiting for its GO (a member `approval_pending`) is not queued, so its members are
  never read as open here; the members of a queued group are `queued`, `released`, `canceled` or
  `rejected`.
  """
  @spec unfinished_groups(binary(), binary()) :: [binary()]
  def unfinished_groups(org, mission) do
    """
    WITH #{member_cte(:open)}
    SELECT DISTINCT group_id FROM member WHERE stage <> ALL(#{sql_list(@finished)})
    """
    |> query([org, mission])
    |> Enum.map(fn [group_id] -> group_id end)
  end

  # `[group_id, kind, stage, n]` rows of one group to its progress. A target with no members is
  # `excluded` (the stage of `[]`).
  defp fold(group, rows) do
    counted = for [_group, "target", stage, n] <- rows, into: %{}, do: {String.to_atom(stage), n}
    memberless = length(group.targets) - Enum.sum(Map.values(counted))

    progress =
      if memberless > 0,
        do: Map.update(counted, :excluded, memberless, &(&1 + memberless)),
        else: counted

    %{
      progress: progress,
      finished: Enum.all?(Map.keys(progress), &(&1 in @finished)),
      expired: count(rows, "expired"),
      sent: count(rows, "sent")
    }
  end

  defp count(rows, kind), do: Enum.find_value(rows, 0, fn [_g, k, _s, n] -> k == kind && n end)

  @doc """
  A digest of everything a page of `group`'s targets shows that SQL decides: each member's stage,
  reason and times, and the requests holding a waiting target's lane. It changes whenever one of
  them does.
  """
  @spec digest(binary(), binary(), CommandGroup.t()) :: binary()
  def digest(org, mission, %CommandGroup{} = group) do
    {ex_groups, ex_indexes} = excluded_pairs([group])

    [[digest]] =
      query(
        """
        WITH #{member_cte()}, #{tstage_cte()}, #{held_cte()}
        SELECT md5(
          COALESCE((SELECT string_agg(concat_ws(',', target_index, position, stage, reason, occurred, verifiers, last_deadline), ';' ORDER BY target_index, position) FROM member), '')
          || '|' ||
          COALESCE((SELECT string_agg(target_index || ':' || request_id, ';' ORDER BY target_index) FROM held), ''))
        """,
        [org, mission, [group.command_group_id], ex_groups, ex_indexes, nil]
      )

    digest
  end

  @doc """
  A page of `group`'s targets: `%{rows: [%{index, stage, blocked_by}], total, more?}`. `filter`:
  `stages` (a list of stage names or `nil`), `q` (lowercase text or `nil`), `needs_you`,
  `unnamed`, `after_index` and `limit`. `blocked_by` is the request whose uncertain release holds
  a waiting target's lane. `total` counts every target the filter keeps, whatever the cursor.
  """
  @spec targets(binary(), binary(), CommandGroup.t(), map()) :: %{
          rows: [%{index: integer(), stage: atom(), blocked_by: binary() | nil}],
          total: non_neg_integer(),
          more?: boolean()
        }
  def targets(org, mission, %CommandGroup{} = group, filter) do
    {ex_groups, ex_indexes} = excluded_pairs([group])
    limit = filter.limit

    rows =
      query(
        """
        WITH #{member_cte()}, #{tstage_cte()},
        #{held_cte()},
        targets AS (
          SELECT (e->>'index')::int AS idx, e->>'name' AS name, e->>'spacecraft_id' AS spacecraft_id
          FROM commanding.command_groups g
          CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(g.targets_document->'value') = 'array' THEN g.targets_document->'value' ELSE '[]'::jsonb END) e
          WHERE g.organization_id = $1 AND g.mission_id = $2 AND g.command_group_id = ($3::text[])[1]
        ),
        joined AS (
          SELECT t.idx, t.name, t.spacecraft_id, COALESCE(ts.stage, 'excluded') AS stage, h.request_id AS blocked_by
          FROM targets t
          LEFT JOIN tstage ts ON ts.target_index = t.idx
          LEFT JOIN held h ON h.target_index = t.idx
        ),
        filtered AS (
          SELECT * FROM joined
          WHERE ($7::text[] IS NULL OR stage = ANY($7::text[]))
            AND ($8::text IS NULL
                 OR strpos(lower(COALESCE(name, '')), $8::text) > 0
                 OR strpos(lower(COALESCE(spacecraft_id, '')), $8::text) > 0)
            AND (NOT $9::boolean OR stage = ANY(#{sql_list(@needs_you)}) OR blocked_by IS NOT NULL)
            AND (NOT $10::boolean OR name IS NULL OR name = '')
        )
        SELECT 'total' AS kind, NULL::int AS idx, NULL::text AS stage, NULL::text AS blocked_by, count(*)::int AS total FROM filtered
        UNION ALL
        (SELECT 'row', idx, stage, blocked_by, 0 FROM filtered
         WHERE $11::int IS NULL OR idx > $11::int
         ORDER BY idx
         LIMIT $12::int)
        """,
        [
          org,
          mission,
          [group.command_group_id],
          ex_groups,
          ex_indexes,
          nil,
          filter.stages,
          filter.q,
          filter.needs_you,
          filter.unnamed,
          filter.after_index,
          limit + 1
        ]
      )

    page = for ["row", index, stage, blocked_by, _total] <- rows, do: {index, stage, blocked_by}
    [total] = for ["total", _index, _stage, _blocked, total] <- rows, do: total

    %{
      rows:
        page
        |> Enum.take(limit)
        |> Enum.map(fn {index, stage, blocked_by} ->
          %{index: index, stage: String.to_atom(stage), blocked_by: blocked_by}
        end),
      total: total,
      more?: length(page) > limit
    }
  end

  @doc """
  The requests of `group`'s members at `target_indexes` that wait for their contact, as
  `[{target_index, request_id}]` (the members `WithdrawnAfterGo` tests).
  """
  @spec waiting(binary(), binary(), CommandGroup.t(), [integer()]) :: [{integer(), binary()}]
  def waiting(_org, _mission, _group, []), do: []

  def waiting(org, mission, %CommandGroup{} = group, target_indexes) do
    {ex_groups, ex_indexes} = excluded_pairs([group])

    """
    WITH #{member_cte()}
    SELECT target_index, request_id FROM member WHERE stage = 'queued_for_contact'
    """
    |> query([
      org,
      mission,
      [group.command_group_id],
      ex_groups,
      ex_indexes,
      target_indexes
    ])
    |> Enum.map(fn [index, request_id] -> {index, request_id} end)
  end

  # `{[group_id], [index]}`: the targets each `go_excluding` decision left out. Their members are
  # rejected at review; a rejected member of such a target is `excluded`, not `rejected`.
  defp excluded_pairs(groups) do
    pairs =
      for group <- groups, index <- excluded_indexes(group), do: {group.command_group_id, index}

    {Enum.map(pairs, &elem(&1, 0)), Enum.map(pairs, &elem(&1, 1))}
  end

  @doc "The target indexes a `go_excluding` decision left out of `group`."
  @spec excluded_indexes(CommandGroup.t()) :: MapSet.t(integer())
  def excluded_indexes(
        %CommandGroup{decision: %{"kind" => "go_excluding", "excluded" => excluded}} = group
      ) do
    group.targets
    |> Enum.filter(&(&1["spacecraft_id"] in excluded))
    |> MapSet.new(& &1["index"])
  end

  def excluded_indexes(_group), do: MapSet.new()

  defp query(sql, params) do
    %{rows: rows} = Repo.query!(sql, params)
    rows
  end

  defp sql_list(values), do: "ARRAY[" <> Enum.map_join(values, ",", &"'#{&1}'") <> "]::text[]"

  # `$1` organization, `$2` mission, `$3` group ids, `$4`/`$5` the excluded (group, target) pairs,
  # `$6` the target indexes to keep (`nil` for all).
  defp member_cte(scope \\ :groups) do
    """
    #{excluded_cte(scope)},
    #{open_cte(scope)}member AS (
      SELECT s.*,
        (s.stage = 'canceled' AND s.reason = 'expired') AS expired
      FROM (
        SELECT r.command_group_id AS group_id, r.group_target_index AS target_index,
          r.group_position AS position, r.command_request_id AS request_id,
          r.source_endpoint_ref AS lane,
          r.metadata_document->'value'->'cancellation'->>'reason' AS reason,
          GREATEST(r.requested_at, q.enqueued_at, a.attempted_at, a.released_at, v.last_matched, v.last_deadline) AS occurred,
          v.n AS verifiers, v.last_deadline,
          CASE
            WHEN r.lifecycle_state = 'approval_pending' THEN 'awaiting_go'
            WHEN r.lifecycle_state = 'rejected' THEN CASE WHEN ex.idx IS NOT NULL THEN 'excluded' ELSE 'rejected' END
            WHEN r.lifecycle_state = 'canceled' THEN CASE WHEN a.lc = 'release_failed' THEN 'release_failed' ELSE 'canceled' END
            WHEN st.status = 'release_pending' THEN 'radiating'
            WHEN st.status = 'in_flight' THEN 'executed'
            WHEN st.status = 'indeterminate' THEN 'indeterminate'
            WHEN st.status = 'failed' THEN CASE WHEN a.lc = 'release_failed' THEN 'release_failed' ELSE 'verify_failed' END
            WHEN st.status = 'released' THEN CASE WHEN f.satisfied THEN 'verified' ELSE 'no_verifier' END
            ELSE 'queued_for_contact'
          END AS stage
        FROM commanding.command_requests r
        LEFT JOIN excluded ex ON ex.group_id = r.command_group_id AND ex.idx = r.group_target_index
        LEFT JOIN LATERAL (
          SELECT ra.lifecycle_state AS lc, ra.verification_state AS vs, ra.attempted_at, ra.released_at
          FROM commanding.command_release_attempts ra
          WHERE ra.organization_id = r.organization_id AND ra.mission_id = r.mission_id
            AND ra.command_request_id = r.command_request_id
          ORDER BY ra.attempted_at DESC, ra.command_release_attempt_id DESC
          LIMIT 1
        ) a ON true
        LEFT JOIN LATERAL (
          SELECT qe.lifecycle_state AS lc, qe.enqueued_at
          FROM commanding.command_queue_entries qe
          WHERE qe.organization_id = r.organization_id AND qe.mission_id = r.mission_id
            AND qe.command_request_id = r.command_request_id
          ORDER BY qe.queue_lane_key DESC, qe.priority DESC, qe.queue_sequence DESC, qe.command_queue_entry_id DESC
          LIMIT 1
        ) q ON true
        CROSS JOIN LATERAL (
          SELECT count(*) AS n,
            COALESCE(bool_or(vi.lifecycle_state IN ('failed', 'timed_out')), false) AS failed,
            COALESCE(bool_or(vi.lifecycle_state = 'pending'), false) AS pending,
            COALESCE(bool_or(vi.lifecycle_state = 'pending'
              AND (vi.timeout_at IS NULL OR vi.timeout_at > (now() AT TIME ZONE 'utc'))), false) AS pending_live,
            COALESCE(bool_or(vi.lifecycle_state IN ('failed', 'timed_out', 'pending')), false) AS unsettled,
            COALESCE(bool_and(vi.lifecycle_state = 'satisfied'), false) AS all_satisfied,
            max(vi.matched_at) AS last_matched, max(vi.timeout_at) AS last_deadline
          FROM commanding.command_verifier_instances vi
          WHERE vi.organization_id = r.organization_id AND vi.mission_id = r.mission_id
            AND vi.command_request_id = r.command_request_id
        ) v
        CROSS JOIN LATERAL (
          SELECT
            (COALESCE(r.verification_state IN ('failed', 'timed_out'), false)
              OR COALESCE(a.vs IN ('failed', 'timed_out'), false) OR v.failed
              OR (v.pending AND NOT v.pending_live)) AS failed,
            ((COALESCE(r.verification_state = 'pending', false)
              OR COALESCE(a.vs = 'pending', false) OR v.pending)
              AND NOT (v.pending AND NOT v.pending_live)) AS pending,
            (NOT v.unsettled AND ((v.n > 0 AND v.all_satisfied)
              OR COALESCE(CASE WHEN a.lc IS NOT NULL THEN a.vs ELSE r.verification_state END = 'satisfied', false))) AS satisfied
        ) f
        CROSS JOIN LATERAL (
          SELECT CASE
            WHEN f.failed THEN 'failed'
            WHEN a.lc = 'release_uncertain' THEN 'indeterminate'
            WHEN a.lc = 'release_failed' THEN 'failed'
            WHEN a.lc = 'release_pending' THEN 'release_pending'
            WHEN q.lc = 'release_pending' THEN 'release_pending'
            WHEN a.lc = 'released' THEN CASE WHEN f.pending THEN 'in_flight' ELSE 'released' END
            WHEN q.lc = 'pending' THEN 'queued'
            ELSE r.lifecycle_state
          END AS status
        ) st
        WHERE r.organization_id = $1 AND r.mission_id = $2 AND #{scope_where(scope)}
      ) s
    )
    """
  end

  # The groups' members (`$3` the groups, `$4`/`$5` their excluded targets, `$6` the targets to
  # keep) or, for `:open`, the mission's open requests only (`$1`, `$2`).
  defp excluded_cte(:groups),
    do: "excluded AS (SELECT * FROM unnest($4::text[], $5::int[]) AS ex(group_id, idx))"

  defp excluded_cte(:open),
    do: "excluded AS (SELECT NULL::text AS group_id, NULL::int AS idx WHERE false)"

  defp scope_where(:groups),
    do:
      "r.command_group_id = ANY($3::text[]) AND ($6::int[] IS NULL OR r.group_target_index = ANY($6::int[]))"

  defp scope_where(:open),
    do: "r.command_request_id IN (SELECT command_request_id FROM open_request)"

  # The requests that can still be at a stage that is not final: queued, an entry waiting or
  # releasing, an attempt releasing or uncertain, a verification pending. A failed or timed-out
  # verification, or a failed release, is final, so those alone don't count. Each condition
  # implies the predicate of one of R37's partial indexes (`Queue.OpenRequests`), so each is an
  # index read of the open rows; a request in none of them is settled.
  defp open_cte(:groups), do: ""

  defp open_cte(:open) do
    """
    open_request AS (
      SELECT command_request_id FROM commanding.command_requests
      WHERE organization_id = $1 AND mission_id = $2
        AND (lifecycle_state = 'queued' OR verification_state = 'pending')
      UNION
      SELECT command_request_id FROM commanding.command_queue_entries
      WHERE organization_id = $1 AND mission_id = $2 AND lifecycle_state IN ('pending', 'release_pending')
      UNION
      SELECT command_request_id FROM commanding.command_release_attempts
      WHERE organization_id = $1 AND mission_id = $2
        AND (lifecycle_state IN ('release_pending', 'release_uncertain') OR verification_state = 'pending')
      UNION
      SELECT command_request_id FROM commanding.command_verifier_instances
      WHERE organization_id = $1 AND mission_id = $2 AND lifecycle_state = 'pending'
    ),
    """
  end

  # One stage per target: its first unfinished member's, else its last member's.
  defp tstage_cte do
    """
    tstage AS (
      SELECT DISTINCT ON (group_id, target_index) group_id, target_index, stage
      FROM member
      ORDER BY group_id, target_index,
        (stage = ANY(#{sql_list(@finished)})),
        CASE WHEN stage = ANY(#{sql_list(@finished)}) THEN -position ELSE position END
    )
    """
  end

  # The request whose uncertain release holds the lane of each waiting target (the newest such
  # attempt on the lane of the target's last member).
  defp held_cte do
    """
    tlane AS (
      SELECT target_index, (array_agg(lane ORDER BY position DESC))[1] AS lane FROM member GROUP BY target_index
    ),
    held AS (
      SELECT ts.target_index, b.request_id
      FROM tstage ts
      JOIN tlane tl ON tl.target_index = ts.target_index
      JOIN LATERAL (
        SELECT ua.command_request_id AS request_id
        FROM commanding.command_release_attempts ua
        WHERE ua.organization_id = $1 AND ua.mission_id = $2
          AND ua.source_endpoint_ref = tl.lane AND ua.lifecycle_state = 'release_uncertain'
        ORDER BY ua.attempted_at DESC, ua.command_release_attempt_id DESC
        LIMIT 1
      ) b ON true
      WHERE ts.stage = 'queued_for_contact'
    )
    """
  end
end
