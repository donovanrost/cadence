defmodule Cadence.Commanding.CommandGroups.ReadUpdateScopeTest do
  @moduledoc """
  R48b (QA-2206): what a commanding change says it is about. A change of one group is scoped to
  it, so another group's channel is not woken; a change that cannot say which group it concerns
  is `:all`, which wakes every group's channel (a wrong `{:group, id}` would hide a change).
  """
  use Cadence.DataCase, async: false

  import Cadence.CommandGroupFixtures
  import Ecto.Query

  alias Cadence.Commanding.CommandGroups.{GroupAbort, GroupDecision, GroupNotes, GroupSubmission}
  alias Cadence.Commanding.Queue.{ActivationParticipant, CommandRequestRow}
  alias Cadence.Platform.{Repo, ScopedReadUpdates}

  setup do
    c = setup!(2)

    draft =
      draft(c.spacecraft, [command(c, "SET_COUNTER", %{"amount" => 2})], %{
        log_entry: "Reset counters"
      })

    :ok = ScopedReadUpdates.subscribe(:commanding_changed, c.org, c.mission)

    {:ok, group} =
      GroupSubmission.submit(c.scope, c.mission, draft, preflight_digest: digest(c, draft))

    Map.merge(c, %{group: group, operator: operator!(c), id: group.command_group_id})
  end

  # Every message since the last call, as the scopes they carry.
  defp scopes(c) do
    receive do
      {:commanding_changed, org, mission, scope} when {org, mission} == {c.org, c.mission} ->
        [scope | scopes(c)]
    after
      0 -> []
    end
  end

  test "submitting a group is about that group", c do
    assert {:group, c.id} in scopes(c)
  end

  test "a note on a group is about that group", c do
    _submitted = scopes(c)
    assert {:ok, _event} = GroupNotes.add(c.operator, c.mission, c.id, "a note") |> normalize()
    assert scopes(c) == [{:group, c.id}]
  end

  test "deciding a group is about that group", c do
    _submitted = scopes(c)

    assert {:ok, _group} =
             GroupDecision.decide(c.operator, c.mission, c.id, %{
               kind: :go,
               expected_review: GroupDecision.review_token(c.group)
             })

    assert {:group, c.id} in scopes(c)
    assert Enum.all?(scopes(c), &(&1 == {:group, c.id}))
  end

  test "aborting a group is about that group", c do
    _submitted = scopes(c)
    assert {:ok, _group} = GroupAbort.abort(c.operator, c.mission, c.id, "Stand down")
    assert {:group, c.id} in scopes(c)
  end

  test "canceling one member is about its group, not every group", c do
    _submitted = scopes(c)
    [request_id | _] = member_request_ids(c.id)

    assert {:ok, _canceled} =
             GroupAbort.cancel_request(c.operator, c.mission, request_id, "Not now")

    assert scopes(c) == [{:groups, [c.id]}]
  end

  test "an activation that cancels waiting commands is about their groups", c do
    _submitted = scopes(c)
    ids = member_request_ids(c.id)

    assert :ok =
             ActivationParticipant.after_activation(c.org, c.mission, %{
               stage: :announced,
               outputs: %{commanding: %{canceled_request_ids: ids}}
             })

    assert scopes(c) == [{:groups, [c.id]}]
  end

  defp member_request_ids(group_id) do
    CommandRequestRow
    |> where([r], r.command_group_id == ^group_id)
    |> select([r], r.command_request_id)
    |> Repo.all()
  end

  defp normalize(:ok), do: {:ok, :noted}
  defp normalize(other), do: other
end
