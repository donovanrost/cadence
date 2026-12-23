defmodule Cadence.Fleet.ChangeSets.StagingSummaryTest do
  @moduledoc """
  QA-2105: the queue's 24 h check reads the set's staged count, oldest staged time and authors
  in two statements, and they are the ones the full read (`ChangeSets.current/3`, every change
  and every op) has. The ops of the full read come in one statement, not one per change.
  """
  use Cadence.DataCase, async: false

  alias Cadence.Fleet.ChangeSets

  @now ~U[2026-12-17 08:00:00.000000Z]
  @mira %{"kind" => "user", "id" => "user-1", "name" => "Mira K."}
  @sam %{"kind" => "service", "id" => "svc-1", "name" => "Sam"}

  setup do
    %{organization: org, mission: mission} = persist_mission_scope("org-2105", "mission-2105")
    org_id = org.organization_id
    mission_id = mission.mission_id
    set = "config_change_set-2105"

    Repo.query!(
      """
      INSERT INTO fleet.mission_config_change_sets (change_set_id, organization_id, mission_id, state,
        version, base_revision_number, opened_by, opened_at, inserted_at, updated_at)
      VALUES ($1, $2, $3, 'open', 3, 1, $4, $5, $5, $5)
      """,
      [set, org_id, mission_id, @mira, @now]
    )

    # Staged: 1 (Mira, 30 h ago), 2 (Sam), 3 (Mira); one withdrawn change that is not counted.
    changes = [
      {1, "staged", @mira, -30},
      {2, "staged", @sam, -5},
      {3, "staged", @mira, -2},
      {4, "withdrawn", @sam, -40}
    ]

    Repo.insert_all(
      "mission_config_changes",
      for(
        {n, state, author, hours} <- changes,
        do: change(set, org_id, mission_id, n, state, author, hours)
      ),
      prefix: "fleet"
    )

    Repo.insert_all(
      "mission_config_ops",
      for(
        {n, _state, _author, _hours} <- changes,
        k <- 1..2,
        do: op(set, org_id, mission_id, n, k)
      ),
      prefix: "fleet"
    )

    %{organization_id: org_id, mission_id: mission_id, set: set}
  end

  test "the summary has the set's fields the full read has", c do
    full = ChangeSets.current(c.organization_id, c.mission_id).change_set
    summary = ChangeSets.staging_summary(c.mission_id)

    assert summary.id == c.set
    assert summary.staged_count == 3

    assert summary.oldest_staged_at ==
             full.changes |> Enum.map(& &1.staged_at) |> Enum.min(DateTime)

    assert Map.take(summary, [:id, :state, :base_revision, :opened_at, :submitted_at, :authors]) ==
             Map.take(full, [:id, :state, :base_revision, :opened_at, :submitted_at, :authors])

    assert length(summary.authors) == 2

    assert summary.staged_count == full.staged_count
    refute Map.has_key?(summary, :changes)
  end

  test "no active set, no summary", c do
    assert ChangeSets.staging_summary("mission-without-a-set") == nil
    assert c.set
  end

  test "the full read asks for the ops of all its changes once", c do
    statements = statements(fn -> ChangeSets.current(c.organization_id, c.mission_id) end)
    assert Enum.count(statements, &(&1 =~ ~s("mission_config_ops"))) == 1, inspect(statements)

    full = ChangeSets.current(c.organization_id, c.mission_id).change_set
    assert [first | _] = full.changes
    assert [%{payload: %{"value" => 1}}, %{payload: %{"value" => 2}}] = first.ops
    assert [%{ops: [_, _]}] = full.withdrawn
  end

  test "the summary is two statements for the changes however many there are", c do
    statements = statements(fn -> ChangeSets.staging_summary(c.mission_id) end)
    assert Enum.count(statements, &(&1 =~ ~s("mission_config_changes"))) == 2, inspect(statements)
    refute Enum.any?(statements, &(&1 =~ ~s("mission_config_ops")))
  end

  defp change(set, org, mission, n, state, author, hours) do
    at = DateTime.add(@now, hours * 3_600)

    %{
      change_id: "change-2105-#{n}",
      change_set_id: set,
      organization_id: org,
      mission_id: mission,
      author: author,
      author_key: "#{author["kind"]}:#{author["id"]}",
      staged_at: at,
      summary: "Change #{n}",
      source: %{},
      state: state,
      position: n,
      inserted_at: at,
      updated_at: at
    }
  end

  defp op(set, org, mission, n, k) do
    %{
      op_id: "op-2105-#{n}-#{k}",
      change_id: "change-2105-#{n}",
      change_set_id: set,
      organization_id: org,
      mission_id: mission,
      position: k,
      kind: "spacecraft",
      entity_id: "sc-#{n}",
      action: "update",
      payload: %{"value" => k},
      base: %{},
      touched_paths: ["display_name"]
    }
  end

  defp statements(fun) do
    handler = {__MODULE__, make_ref()}
    parent = self()

    :telemetry.attach(
      handler,
      [:cadence, :repo, :query],
      fn _event, _measurements, %{query: query}, _config -> send(parent, {:sql, query}) end,
      nil
    )

    fun.()
    :telemetry.detach(handler)
    drain([])
  end

  defp drain(acc) do
    receive do
      {:sql, query} -> drain([query | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
