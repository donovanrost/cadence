defmodule Cadence.GroupStageFixtures do
  @moduledoc """
  Command groups with members in exact states, for the tests of a group's SQL stages and pages
  (`MemberStages`, `Page`): a group of named targets, and members stored as given with the queue
  entry, release attempt and verifier instances a state mix needs, none of it validated.

  A member `spec` is a map: `lifecycle` (request state, default `:queued`), `verification`
  (request verification state), `entry` (queue entry state or nil), `attempt` (`{state,
  verification}` or nil), `verifiers` (instance states), `lane` (the request's source endpoint),
  `cancellation` (a cancellation reason in the request's metadata).
  """

  alias Cadence.Boundary.Ids
  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Commanding.Queue.CommandVerifierInstance
  alias Cadence.Commanding.Queue.Contracts.{CommandQueueEntry, CommandReleaseAttempt}
  alias Cadence.Commanding.Requests.Contracts.CommandRequest

  alias Cadence.Commanding.Queue.{
    CommandQueueEntryRow,
    CommandReleaseAttemptRow,
    CommandVerifierInstanceRow
  }

  alias Cadence.Commanding.Queue.Groups.{CommandGroupEventRow, GroupStore}
  alias Cadence.CommandMemberFixtures
  alias Cadence.CommandReviewFixtures, as: Fixtures
  alias Cadence.Platform.Repo

  @at ~U[2026-12-01 12:00:00.000000Z]

  @doc "An organization and mission: `%{org, mission, scope}`."
  def scope!, do: Fixtures.scope!()

  @doc """
  A queued group of `count` targets (`sc-<i>` named `SAT <i>`), in the context `c`. `opts`:
  `decision` (a stored decision document), `state`, `requested_by` (user id, default `requester`),
  `approver` (the named approver's user id), `requested_at` (seconds after the fixed start).
  """
  def group!(c, count, opts \\ []) do
    id = Ids.new("command_group_stage")

    {:ok, group} =
      GroupStore.insert_group(
        CommandGroup.new(%{
          command_group_id: id,
          organization_id: c.org,
          mission_id: c.mission,
          state: Keyword.get(opts, :state, :queued),
          title: "Stage group",
          requested_by: %{
            "actor_kind" => "user",
            "user_id" => Keyword.get(opts, :requested_by, "requester")
          },
          requested_approver_user_id: Keyword.get(opts, :approver),
          requested_at: DateTime.add(@at, Keyword.get(opts, :requested_at, 0), :second),
          resolved_at: @at,
          member_count: count,
          decision: Keyword.get(opts, :decision),
          targets:
            for i <- 0..(count - 1)//1 do
              %{
                "index" => i,
                "spacecraft_id" => "sc-#{i}",
                "name" => "SAT #{i}",
                "scid" => 7,
                "source_endpoint_id" => "endpoint-#{i}"
              }
            end
        })
      )

    group
  end

  @doc "Stores one member of `group` at (`target_index`, `position`) in the state `spec` names."
  def member!(c, group, target_index, position, spec \\ %{}) do
    lane = Map.get(spec, :lane, "lane-#{target_index}")

    request =
      CommandRequest.new(%{
        command_request_id: Ids.new("command_request"),
        organization_id: c.org,
        mission_id: c.mission,
        source_endpoint_ref: lane,
        mission_model_revision_id: "model_review",
        command_id: "command_review",
        command_name: "Set_power",
        command_display_name: "Set power",
        lifecycle_state: Map.get(spec, :lifecycle, :queued),
        verification_state: Map.get(spec, :verification),
        requested_by: %{"actor_kind" => "user", "user_id" => "requester"},
        requested_at: @at,
        metadata: cancellation(spec)
      })
      |> then(
        &CommandMemberFixtures.insert!(c.org, &1,
          group: group.command_group_id,
          target_index: target_index,
          position: position
        )
      )

    entry = spec |> Map.get(:entry) |> entry!(c, request)

    attempt =
      case Map.get(spec, :attempt) do
        nil -> nil
        {state, verification} -> attempt!(c, request, entry, state, verification)
      end

    for state <- Map.get(spec, :verifiers, []), do: verifier!(c, request, attempt, state)
    request
  end

  @doc "A timeline event of `group`, `seconds` after the fixed start."
  def event!(group, kind, seconds, payload \\ %{}) do
    %{
      command_group_id: group.command_group_id,
      mission_id: group.mission_id,
      kind: kind,
      at: DateTime.add(@at, seconds, :second),
      payload: payload
    }
    |> CommandGroupEventRow.changeset()
    |> Repo.insert!()
  end

  defp cancellation(%{cancellation: reason}), do: %{"cancellation" => %{"reason" => reason}}
  defp cancellation(_spec), do: %{}

  defp entry!(nil, _c, _request), do: nil

  defp entry!(state, c, request) do
    %{
      command_request_id: request.command_request_id,
      organization_id: c.org,
      mission_id: c.mission,
      source_endpoint_ref: request.source_endpoint_ref,
      queue_lane_key: request.source_endpoint_ref,
      queue_sequence: System.unique_integer([:positive]),
      lifecycle_state: state,
      enqueued_at: @at
    }
    |> CommandQueueEntry.new()
    |> CommandQueueEntryRow.changeset()
    |> Repo.insert!()
  end

  defp attempt!(c, request, entry, state, verification) do
    entry = entry || entry!(:pending, c, request)

    %{
      organization_id: c.org,
      mission_id: c.mission,
      command_queue_entry_id: entry.command_queue_entry_id,
      command_request_id: request.command_request_id,
      source_endpoint_ref: request.source_endpoint_ref,
      realized_contact_id: "contact-1",
      mission_model_revision_id: request.mission_model_revision_id,
      command_id: request.command_id,
      lifecycle_state: state,
      verification_state: verification,
      released_by: %{},
      attempted_at: DateTime.add(@at, 5, :second),
      released_at: if(state == :released, do: DateTime.add(@at, 6, :second))
    }
    |> CommandReleaseAttempt.new()
    |> CommandReleaseAttemptRow.changeset()
    |> Repo.insert!()
  end

  defp verifier!(c, request, attempt, state) do
    %{
      organization_id: c.org,
      mission_id: c.mission,
      command_request_id: request.command_request_id,
      command_release_attempt_id: attempt && attempt.command_release_attempt_id,
      source_endpoint_ref: request.source_endpoint_ref,
      mission_model_revision_id: request.mission_model_revision_id,
      command_id: request.command_id,
      verifier_id: "v1",
      verifier_name: "Verifier",
      lifecycle_state: state,
      timeout_at: DateTime.add(@at, 60, :second),
      matched_at: if(state in [:satisfied, :failed], do: DateTime.add(@at, 30, :second))
    }
    |> CommandVerifierInstance.new()
    |> CommandVerifierInstanceRow.changeset()
    |> Repo.insert!()
  end
end
