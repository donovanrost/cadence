defmodule Cadence.Fleet.ActivationApplyAttentionTest do
  @moduledoc """
  QA-2107: the source reads the mission's open problems and the last minute's resolutions from
  SQL, and raises what it raised when it read every execution. The oracle is the earlier rule,
  computed here over every row of a mixed history: failures before and after a success,
  stalled and fresh runs, a resumed run that succeeded and one that did not.
  """
  use Cadence.DataCase, async: false

  import Cadence.ConfigurationFixtures

  alias Cadence.Fleet.ActivationApplyAttention
  alias Cadence.Fleet.ActivationExecution, as: ControlActivations
  alias Cadence.Fleet.ActivationExecution.ExecutionRow

  @hour 3_600
  @user %{"kind" => "user", "id" => "operator"}

  setup do
    mission = configuration_mission("apply-attention")
    now = DateTime.utc_now() |> DateTime.truncate(:microsecond)
    ago = fn seconds -> DateTime.add(now, -seconds) end

    # Oldest first. Failed 1 is superseded by success 2 (long ago); failed 6 by success 5, a resumed
    # run that completed just now (applied, and failed 6 resolves as superseded); failed 3 and
    # stalled 4 started after it and are open; fresh 7 is still running; failed 8 is another mission's.
    rows = [
      {"f1", :failed, ago.(9 * @hour), %{}},
      {"s2", :succeeded, ago.(8 * @hour), %{}},
      {"f6", :failed, ago.(7 * @hour), %{}},
      {"s5", :succeeded, ago.(6 * @hour), @user},
      {"f3", :failed, ago.(4 * @hour), %{}},
      {"p4", :in_progress, ago.(3 * @hour), %{}},
      {"p7", :in_progress, ago.(30), %{}}
    ]

    insert!(mission, rows)
    other = configuration_mission("apply-attention-other")
    insert!(other, [{"f8", :failed, ago.(@hour), %{}}])

    Map.merge(mission, %{now: now})
  end

  test "the open items are the ones the whole-history rule raises", c do
    items = ActivationApplyAttention.items(c.organization_id, c.mission_id)

    assert Enum.map(items, & &1.activation_request_id) == oracle_items(c)
    assert length(items) == 2

    assert ActivationApplyAttention.counts(c.organization_id, c.mission_id) == %{
             open: 2,
             acknowledged: 0
           }
  end

  test "what resolved in the last minute is what the whole-history rule resolves", c do
    since = DateTime.add(c.now, -120)

    resolved =
      c.organization_id
      |> ActivationApplyAttention.resolved_since(c.mission_id, since)
      |> Enum.map(&{&1.id, &1.action})
      |> Enum.sort()

    assert resolved == oracle_resolved(c, since)
    assert resolved |> Enum.map(&elem(&1, 1)) |> Enum.sort() == ["applied", "superseded"]
  end

  # The earlier implementation, over every execution row of the mission.
  defp oracle_items(c) do
    now = DateTime.utc_now()
    rows = all(c)

    rows
    |> Enum.filter(&ControlActivations.stuck_execution?(&1, now))
    |> Enum.reject(&superseded_at(&1, rows))
    |> Enum.sort_by(&ControlActivations.execution_since/1, DateTime)
    |> Enum.map(& &1.activation_request_id)
  end

  defp oracle_resolved(c, since) do
    rows = all(c)

    for row <- rows,
        {action, at} <- List.wrap(resolution(row, rows)),
        DateTime.compare(at, since) != :lt,
        DateTime.diff(DateTime.utc_now(), at) <= 60 do
      {row.activation_request_id, action}
    end
    |> Enum.sort()
  end

  defp resolution(%{status: :succeeded} = row, _rows),
    do:
      if(match?(%{"kind" => "user"}, row.executor_actor_document),
        do: {"applied", row.completed_at}
      )

  defp resolution(row, rows) do
    case superseded_at(row, rows) do
      %DateTime{} = at -> {"superseded", at}
      nil -> nil
    end
  end

  defp superseded_at(row, rows) do
    rows
    |> Enum.find(fn other ->
      other.status == :succeeded and other.activation_request_id != row.activation_request_id and
        DateTime.after?(other.started_at, row.started_at)
    end)
    |> case do
      nil -> nil
      newer -> newer.completed_at
    end
  end

  defp all(c) do
    ExecutionRow
    |> where([e], e.organization_id == ^c.organization_id and e.mission_id == ^c.mission_id)
    |> order_by([e], asc: e.started_at)
    |> Repo.all()
  end

  defp insert!(mission, rows) do
    %{organization_id: org, mission_id: mission_id} = mission
    key = fn name -> "#{mission_id}:#{name}" end

    requests =
      for {name, _status, started, _actor} <- rows,
          do: %{
            activation_request_id: "activation_request:" <> key.(name),
            organization_id: org,
            mission_id: mission_id,
            binding_set_id: "set",
            binding_set_version: 1,
            binding_set_content_sha256: "abc",
            change_class: "mission_data_plane",
            state: "approved",
            requester_actor_kind: "user",
            requester_actor_id: "operator",
            requester_actor_document: %{},
            policy_document: %{},
            requested_at: started,
            decided_at: started,
            metadata: %{},
            inserted_at: started,
            updated_at: started
          }

    executions =
      for {name, status, started, actor} <- rows,
          do: %{
            activation_execution_id: "activation_execution:" <> key.(name),
            activation_request_id: "activation_request:" <> key.(name),
            organization_id: org,
            mission_id: mission_id,
            status: Atom.to_string(status),
            executor_actor_document: actor,
            binding_set_content_sha256: "abc",
            error_document: if(status == :failed, do: %{"code" => "apply_failed"}, else: %{}),
            started_at: started,
            completed_at:
              if(status == :in_progress, do: nil, else: completed(status, started, name)),
            inserted_at: started,
            updated_at: started
          }

    Repo.insert_all("activation_requests", requests, prefix: "fleet")
    Repo.insert_all("activation_executions", executions, prefix: "fleet")
  end

  # Success 5 completed a few seconds ago (inside the resolution window); the rest, a minute after
  # they started.
  defp completed(:succeeded, _started, "s5"), do: DateTime.add(DateTime.utc_now(), -10)
  defp completed(_status, started, _name), do: DateTime.add(started, 60)
end
