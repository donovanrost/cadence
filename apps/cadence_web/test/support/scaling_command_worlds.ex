defmodule CadenceWeb.ScalingCommandWorlds do
  @moduledoc """
  A mission whose command history is shaped by hand, for the reads that count the open commands
  (R62): `open` requests in flight (released, verification pending), each with `attempts` older
  released and verified attempts and `verifiers` settled verifier instances behind its latest
  ones, and `settled` requests that were released and verified (the same history, not open).

  `failed` requests were released and their verification timed out (QA-14102).

  The older attempts are released ones: the product never writes an attempt after a failed or
  uncertain one (QA-6201).
  """

  alias Cadence.Boundary.Ids

  alias Cadence.Commanding.Queue.{
    CommandQueueEntryRow,
    CommandReleaseAttemptRow,
    CommandVerifierInstanceRow
  }

  alias Cadence.Commanding.Queue.CommandVerifierInstance
  alias Cadence.Commanding.Queue.Contracts.{CommandQueueEntry, CommandReleaseAttempt}
  alias Cadence.Commanding.Requests.Contracts.CommandRequest
  alias Cadence.CommandMemberFixtures
  alias Cadence.History.ScalingRecipe
  alias Cadence.Platform.Repo
  alias CadenceWeb.ScalingWorlds

  @doc "A world of `ScalingWorlds.mission/1` (4 spacecraft) with the commands the options name."
  @spec mission(keyword()) :: map()
  def mission(opts) do
    open = Keyword.get(opts, :open, 0)
    settled = Keyword.get(opts, :settled, 0)
    attempts = Keyword.get(opts, :attempts, 0)
    verifiers = Keyword.get(opts, :verifiers, 0)
    failed = Keyword.get(opts, :failed, 0)

    world = ScalingWorlds.mission(spacecraft: 4)
    org = world.org.organization_id
    mission = world.mission.mission_id
    now = DateTime.utc_now()

    for i <- 1..(open + settled)//1 do
      state = if i <= open, do: :pending, else: :satisfied
      command(org, mission, world.endpoints, i, now, state, attempts, verifiers)
    end

    # R144 (QA-14102): requests released whose verification timed out (`failed`), none of them
    # ever settled, so today they never leave the open set.
    for i <- 1..failed//1 do
      command(
        org,
        mission,
        world.endpoints,
        open + settled + i,
        now,
        :timed_out,
        attempts,
        verifiers
      )
    end

    Map.put(world, :open_count, open)
  end

  @doc """
  A mission of `count` command groups of one member each, for the Commands tabs (R55): the odd
  ones waiting for a second GO, the even ones released and verified (so closed, none open).
  """
  @spec groups(pos_integer()) :: map()
  def groups(count) do
    world = ScalingWorlds.mission(spacecraft: 4)
    org = world.org.organization_id
    mission = world.mission.mission_id
    now = DateTime.utc_now()

    for i <- 1..count do
      waiting? = rem(i, 2) == 1

      attrs =
        now
        |> then(&ScalingRecipe.command_request(i, &1, world.endpoints))
        |> Map.merge(%{
          command_request_id: Ids.new("command_request"),
          organization_id: org,
          mission_id: mission,
          lifecycle_state: if(waiting?, do: :approval_pending, else: :released),
          verification_state: if(waiting?, do: nil, else: :satisfied)
        })

      CommandMemberFixtures.insert!(org, CommandRequest.new(attrs),
        group_state: if(waiting?, do: :approval_pending, else: :queued)
      )
    end

    Map.put(world, :count, count)
  end

  @doc """
  A mission with `count` command groups that expired in the last day (R81): each has its `expired`
  timeline event, not seen, so the `expired_group` attention source lists them.
  """
  @spec expired_groups(pos_integer()) :: map()
  def expired_groups(count) do
    world = ScalingWorlds.mission(spacecraft: 4)
    org = world.org.organization_id
    mission = world.mission.mission_id

    Repo.query!(
      """
      INSERT INTO commanding.command_groups
        (command_group_id, organization_id, mission_id, state, title, requested_by_document,
         targets_document, commands_document, requested_at, resolved_at, member_count,
         inserted_at, updated_at)
      SELECT $2::text || '-expired-group-' || n, $1::text, $2::text, 'queued', 'Expired ' || n, '{}'::jsonb,
             '{"value": []}'::jsonb, '{"value": []}'::jsonb,
             now()::timestamp - interval '2 hours', now()::timestamp, 1, now()::timestamp,
             now()::timestamp
      FROM generate_series(1, $3) AS n
      """,
      [org, mission, count]
    )

    Repo.query!(
      """
      INSERT INTO commanding.command_group_events
        (event_id, command_group_id, organization_id, mission_id, kind, at, payload_document)
      SELECT $2::text || '-expired-event-' || n, $2::text || '-expired-group-' || n, $1::text, $2::text, 'expired',
             now()::timestamp - interval '1 hour', '{"value": {"sent": 0}}'::jsonb
      FROM generate_series(1, $3) AS n
      """,
      [org, mission, count]
    )

    Map.put(world, :count, count)
  end

  defp command(org, mission, endpoints, i, now, verification, attempts, verifiers) do
    attrs =
      now
      |> then(&ScalingRecipe.command_request(i, &1, endpoints))
      |> Map.merge(%{
        command_request_id: Ids.new("command_request"),
        organization_id: org,
        mission_id: mission,
        lifecycle_state: :released,
        verification_state: verification
      })

    request = CommandMemberFixtures.insert!(org, CommandRequest.new(attrs))
    entry = entry!(request, :released, now)

    for n <- 1..attempts//1 do
      attempt!(request, entry, :released, :satisfied, DateTime.add(now, -n * 60))
    end

    latest = attempt!(request, entry, :released, verification, now)

    for _n <- 1..verifiers//1, do: verifier!(request, latest, :satisfied)
    verifier!(request, latest, verification)
    :ok
  end

  defp entry!(request, state, at) do
    %{
      command_request_id: request.command_request_id,
      organization_id: request.organization_id,
      mission_id: request.mission_id,
      source_endpoint_ref: request.source_endpoint_ref,
      queue_lane_key: request.source_endpoint_ref,
      queue_sequence: System.unique_integer([:positive]),
      lifecycle_state: state,
      enqueued_at: at
    }
    |> CommandQueueEntry.new()
    |> CommandQueueEntryRow.changeset()
    |> Repo.insert!()
  end

  defp attempt!(request, entry, state, verification, at) do
    %{
      organization_id: request.organization_id,
      mission_id: request.mission_id,
      command_queue_entry_id: entry.command_queue_entry_id,
      command_request_id: request.command_request_id,
      source_endpoint_ref: request.source_endpoint_ref,
      realized_contact_id: "contact-history",
      mission_model_revision_id: request.mission_model_revision_id,
      command_id: request.command_id,
      lifecycle_state: state,
      verification_state: verification,
      released_by: %{},
      attempted_at: at,
      released_at: if(state == :released, do: at)
    }
    |> CommandReleaseAttempt.new()
    |> CommandReleaseAttemptRow.changeset()
    |> Repo.insert!()
  end

  defp verifier!(request, attempt, state) do
    %{
      organization_id: request.organization_id,
      mission_id: request.mission_id,
      command_request_id: request.command_request_id,
      command_release_attempt_id: attempt.command_release_attempt_id,
      source_endpoint_ref: request.source_endpoint_ref,
      mission_model_revision_id: request.mission_model_revision_id,
      command_id: request.command_id,
      verifier_id: "v1",
      verifier_name: "Verifier",
      lifecycle_state: state
    }
    |> CommandVerifierInstance.new()
    |> CommandVerifierInstanceRow.changeset()
    |> Repo.insert!()
  end
end
