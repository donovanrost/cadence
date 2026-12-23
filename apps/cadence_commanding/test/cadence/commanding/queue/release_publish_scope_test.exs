defmodule Cadence.Commanding.Queue.ReleasePublishScopeTest do
  @moduledoc """
  R79 (QA-6401): the owner of the release transaction announces it, with the request's group; the
  primitives inside it announce nothing. A request in no group is `:ungrouped`, never `:all`.
  """
  use Cadence.ProcessDataCase, async: false, support: Cadence.RunningMissionsTestSupport

  alias Cadence.{CommandReviewFixtures, ExactCommandAuthoringFixtures}

  alias Cadence.Commanding.Queue.{
    CommandQueueEntryRow,
    CommandRequestRow,
    ReleaseStore,
    RequestQueueStore
  }

  alias Cadence.Commanding.Queue.Contracts.CommandReleaseAttempt
  alias Cadence.Platform.ScopedReadUpdates

  setup do
    c = CommandReviewFixtures.scope!()
    model = ExactCommandAuthoringFixtures.activate!(c.org, c.mission)

    request =
      CommandReviewFixtures.request!(c, %{
        lifecycle_state: :validated,
        hazardous: false,
        critical: false,
        mission_model_revision_id: model.revision_id,
        command_id: model.commands_by_name["SET_COUNTER"]
      })

    {:ok, %{queue_entry: entry}} =
      Cadence.CommandMemberFixtures.enqueue(
        c.org,
        c.mission,
        request.command_request_id,
        %{"user_id" => c.user.user_id},
        admin_mode: false
      )

    queue = Repo.get!(CommandQueueEntryRow, entry.command_queue_entry_id)
    request = Repo.get!(CommandRequestRow, request.command_request_id)

    attempt =
      CommandReleaseAttempt.new(%{
        organization_id: c.org,
        mission_id: c.mission,
        command_queue_entry_id: queue.command_queue_entry_id,
        command_request_id: request.command_request_id,
        source_endpoint_ref: request.source_endpoint_ref,
        realized_contact_id: "publish-scope-contact",
        mission_model_revision_id: request.mission_model_revision_id,
        command_id: request.command_id,
        encoded_binary_base64: Base.encode64(<<1>>),
        encoded_size_bytes: 1,
        released_by: %{},
        attempted_at: DateTime.utc_now()
      })

    :ok = ScopedReadUpdates.subscribe(:commanding_changed, c.org, c.mission)
    {:ok, Map.merge(c, %{queue: queue, request: request, attempt: attempt})}
  end

  defp scopes(c) do
    receive do
      {:commanding_changed, org, mission, scope} when {org, mission} == {c.org, c.mission} ->
        [scope | scopes(c)]
    after
      0 -> []
    end
  end

  test "the attempt and the queue claim alone announce nothing", c do
    assert {:ok, _attempt} = ReleaseStore.persist(c.org, c.attempt)
    assert {:ok, _claimed} = RequestQueueStore.claim_for_release(c.queue)
    assert scopes(c) == []
  end

  test "claiming announces the request's group, once", c do
    assert {:ok, %{attempt: _attempt}} = ReleaseStore.claim(c.queue, c.request, c.attempt)
    assert scopes(c) == [ScopedReadUpdates.group_scope(c.request.command_group_id)]
  end
end
