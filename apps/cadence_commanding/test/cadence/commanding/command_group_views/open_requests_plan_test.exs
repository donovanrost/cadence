defmodule Cadence.Commanding.CommandGroupViews.OpenRequestsPlanTest do
  @moduledoc """
  R158 (QA-MS3f01): `MemberStages.unfinished_groups/2` (the Commands list's "pending" and "awaiting"
  tabs and every group page that needs the unfinished set) finds the open requests from the partial
  indexes of the states a request is still live in. Its release-attempt branch asks for
  `release_pending`, `release_uncertain` or a pending verification; the only partial index it could
  use also held every failed release and failed verification, so it fetched each of those heap
  pages (1,920 attempts, 1,216 pages on the aged restore) to throw them away. The rows the attempt
  branch examines stay the same at 20 and at 3,000 failed attempts.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Commanding.CommandGroupViews.MemberStages
  alias Cadence.GroupStageFixtures, as: Stages
  alias Cadence.Platform.Repo

  setup do
    c = Stages.scope!()
    group = Stages.group!(c, 3)

    # An open request (its attempt is uncertain), a failed release and a failed verification.
    Stages.member!(c, group, 0, 0, %{
      lifecycle: :released,
      entry: :released,
      attempt: {:release_uncertain, nil}
    })

    Stages.member!(c, group, 1, 0, %{
      lifecycle: :released,
      entry: :released,
      attempt: {:release_failed, nil}
    })

    Stages.member!(c, group, 2, 0, %{
      lifecycle: :released,
      entry: :released,
      attempt: {:released, :failed}
    })

    Map.put(c, :group, group)
  end

  # `n` more failed attempts, each of a request of its own (the settled history of failures).
  defp fail_more!(c, n) do
    Repo.query!(
      """
      INSERT INTO commanding.command_release_attempts
      SELECT a.command_release_attempt_id || '-more-' || g.n || '-' || $3::text, a.organization_id,
             a.mission_id, a.command_queue_entry_id, a.command_request_id || '-more-' || g.n,
             a.source_endpoint_ref,
             a.realized_contact_id, a.path_id, a.transport_binding_id, a.mission_model_revision_id,
             a.command_id, a.command_name, a.layout_kind, a.preferred_uplink_service, a.apid,
             a.service_type, a.service_subtype, a.opcode_document, a.encoded_binary_base64,
             a.encoded_size_bytes, a.lifecycle_state, a.failure_reason, a.released_by_document,
             a.attempted_at - g.n * interval '1 minute', a.released_at, a.metadata_document,
             a.inserted_at, a.updated_at, a.verification_state, a.resolution_evidence
      FROM commanding.command_release_attempts a, generate_series(1, $2::int) AS g(n)
      WHERE a.organization_id = $1 AND a.lifecycle_state = 'release_failed'
      """,
      [c.org, n, Integer.to_string(System.unique_integer([:positive]))]
    )

    Repo.query!("ANALYZE commanding.command_release_attempts")
  end

  # The statement `unfinished_groups/2` runs, as the repo reports it.
  defp statement(c) do
    ref = make_ref()
    parent = self()
    id = "open-requests-plan-#{inspect(ref)}"

    :telemetry.attach(
      id,
      [:cadence, :repo, :query],
      fn _event, _measure, meta, _ -> send(parent, {ref, meta[:query], meta[:params]}) end,
      nil
    )

    try do
      MemberStages.unfinished_groups(c.org, c.mission)
    after
      :telemetry.detach(id)
    end

    receive do
      {^ref, sql, params} when is_binary(sql) -> if sql =~ "open_request", do: {sql, params}
    after
      0 -> nil
    end
  end

  defp attempt_rows_examined(c) do
    {sql, params} = statement(c)
    %{rows: rows} = Repo.query!("EXPLAIN (ANALYZE, FORMAT JSON) " <> sql, params)
    [%{"Plan" => plan}] = rows |> hd() |> hd()

    plan
    |> scans()
    |> Enum.filter(fn {relation, _rows} -> relation == "command_release_attempts" end)
    |> Enum.map(&elem(&1, 1))
    |> Enum.sum()
  end

  # Rows each scan node examined: the ones it returned and the ones its filters threw away.
  defp scans(%{"Relation Name" => relation} = node) do
    examined =
      (node["Actual Rows"] + Map.get(node, "Rows Removed by Filter", 0) +
         Map.get(node, "Rows Removed by Index Recheck", 0)) * node["Actual Loops"]

    [{relation, examined} | children(node)]
  end

  defp scans(node), do: children(node)
  defp children(node), do: node |> Map.get("Plans", []) |> Enum.flat_map(&scans/1)

  test "the open-request read examines the live attempts, not the failed ones", c do
    fail_more!(c, 20)
    small = attempt_rows_examined(c)
    fail_more!(c, 3_000)
    large = attempt_rows_examined(c)

    # Equal but for the probes of a node or two: the failed history adds none.
    assert large <= small + 4, "attempt rows examined: #{small} at 20 failed, #{large} at 3,020"
    assert large <= 10
  end

  test "an uncertain release is still an open request", c do
    assert MemberStages.unfinished_groups(c.org, c.mission) == [c.group.command_group_id]
  end
end
