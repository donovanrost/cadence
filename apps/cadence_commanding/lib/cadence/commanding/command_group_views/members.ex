defmodule Cadence.Commanding.CommandGroupViews.Members do
  @moduledoc """
  The members of a page of a command group's targets, as the group screens show them (`stage`,
  `end_reason`, `caused_by`, `failure_reason`, times) and the targets that hold them.

  A member's `stage` comes from the existing command status (`Cadence.Commanding.Commands`), so
  Uplink shows exactly what the commands pages show. Only the members of the targets asked for are
  read: the page's, never the group's. `MemberStages` derives the same stage in SQL to count and
  filter; `command_group_stages_test.exs` holds the two together.

      awaiting_go | queued_for_contact | radiating | executed | verified
      | no_verifier | verify_failed | release_failed | indeterminate
      | canceled | rejected | excluded

  `end_reason` says why a member ended without radiating (`aborted`, `release_basis_changed`,
  `earlier_command_failed`, `expired`, `catalog_changed`, `spacecraft_archived`,
  `excluded_at_review`, `canceled`, `rejected`). A target's `stage` is the stage of its first
  unfinished member, or of its last member when all are finished.
  """

  alias Cadence.Commanding.CommandGroups, as: ControlCommandGroups
  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Commanding.CommandGroupViews.{MemberStages, VerifyTimes}
  alias Cadence.Commanding.Commands
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.SpacecraftMetadata

  @finished MemberStages.finished()
  @no_placement %{plane: nil, slot: nil, phase_deg: nil}

  @doc """
  The targets at `rows` (`%{index, blocked_by}`, in order) with their members: the group's own
  target facts, the target's stage and `last_event_at`, and `blocked` when another request's
  uncertain release holds its lane.
  """
  @spec targets(binary(), binary(), CommandGroup.t(), [map()]) :: [map()]
  def targets(_org, _mission, _group, []), do: []

  def targets(org, mission, %CommandGroup{} = group, rows) do
    indexes = Enum.map(rows, & &1.index)
    members = ControlCommandGroups.members_at(org, mission, group.command_group_id, indexes)
    excluded = MemberStages.excluded_indexes(group)
    command_rows = command_rows(org, mission, members)

    by_target =
      members
      |> Enum.map(&member(&1, Map.get(command_rows, &1.command_request_id), excluded))
      |> Enum.group_by(& &1.target_index)

    facts = Map.new(group.targets, &{&1["index"], &1})
    placements = placements(org, mission, rows, facts)

    Enum.map(rows, fn %{index: index, blocked_by: blocked_by} ->
      target = Map.get(facts, index, %{})
      own = by_target |> Map.get(index, []) |> Enum.sort_by(& &1.position)

      %{
        index: index,
        spacecraft_id: target["spacecraft_id"],
        name: target["name"],
        scid: target["scid"],
        placement: Map.get(placements, target["spacecraft_id"], @no_placement),
        stage: target_stage(own),
        members: own,
        blocked: blocked(blocked_by),
        last_event_at:
          own
          |> Enum.map(& &1.occurred_at)
          |> Enum.reject(&is_nil/1)
          |> Enum.max(DateTime, fn -> nil end)
      }
    end)
  end

  # Where the matrix draws each craft of the page (plane, slot, phase), one bounded read by id.
  # A craft that is gone or has none of them draws in the flat layout.
  defp placements(org, mission, rows, facts) do
    ids =
      rows
      |> Enum.flat_map(&List.wrap(get_in(facts, [&1.index, "spacecraft_id"])))
      |> Enum.uniq()

    ids
    |> Enum.chunk_every(100)
    |> Enum.reduce(%{}, fn chunk, acc ->
      {:ok, found} = Spacecraft.fetch_spacecrafts(org, mission, chunk)

      Enum.reduce(found, acc, fn {id, sc}, inner ->
        Map.put(inner, id, %{
          plane: SpacecraftMetadata.integer(sc.metadata, "plane"),
          slot: SpacecraftMetadata.integer(sc.metadata, "slot"),
          phase_deg: SpacecraftMetadata.phase_deg(sc.metadata)
        })
      end)
    end)
  end

  defp blocked(nil), do: nil
  defp blocked(request_id), do: %{reason: :lane_release_uncertain, command_request_id: request_id}

  defp command_rows(_org, _mission, []), do: %{}

  defp command_rows(org, mission, members) do
    org
    |> Commands.snapshot(mission,
      requests: fn _org, _mission, _opts -> members end,
      request_ids: Enum.map(members, & &1.command_request_id),
      target_names: fn _, _, _ -> %{} end
    )
    |> Map.fetch!(:rows)
    |> Map.new(&{&1.command_request_id, &1})
  end

  @doc false
  def member(request, row, excluded) do
    stage = stage(request, row, MapSet.member?(excluded, request.group_slot.target_index))

    %{
      position: request.group_slot.position,
      target_index: request.group_slot.target_index,
      request_id: request.command_request_id,
      command_id: request.command_id,
      command_name: request.command_name,
      stage: stage,
      end_reason: end_reason(request, stage),
      caused_by: caused_by(request),
      failure_reason: failure_reason(request, stage),
      occurred_at: row && row.occurred_at
    }
    # verify_by, and (U69 A4a) verified_at, timed_out_at, failed_at.
    |> Map.merge(VerifyTimes.fields(row))
  end

  # #795: why a member failed, from the same facts the `member_failed` event states it from (so a
  # card needn't search a paged log for it): a refused release, or how its verification ended.
  defp failure_reason(_request, :release_failed), do: :release_failed
  defp failure_reason(%{verification_state: :timed_out}, :verify_failed), do: :verify_timed_out
  defp failure_reason(_request, :verify_failed), do: :verify_failed
  defp failure_reason(_request, _stage), do: nil

  defp stage(%{lifecycle_state: :approval_pending}, _row, _excluded), do: :awaiting_go
  defp stage(%{lifecycle_state: :rejected}, _row, true), do: :excluded
  defp stage(%{lifecycle_state: :rejected}, _row, false), do: :rejected
  # A release refused by the uplink (#33) cancels the request and fails its attempt.
  defp stage(
         %{lifecycle_state: :canceled},
         %{release_attempt: %{lifecycle_state: :release_failed}},
         _
       ),
       do: :release_failed

  defp stage(%{lifecycle_state: :canceled}, _row, _excluded), do: :canceled
  defp stage(_request, nil, _excluded), do: :queued_for_contact
  defp stage(_request, row, _excluded), do: row_stage(row)

  @doc """
  A command status row's member stage (also Investigate's Uplink tab, released rows).
  """
  @spec row_stage(map()) :: atom()
  def row_stage(%{status: :release_pending}), do: :radiating
  def row_stage(%{status: :in_flight}), do: :executed
  def row_stage(%{status: :indeterminate}), do: :indeterminate

  def row_stage(%{status: :failed, release_attempt: %{lifecycle_state: :release_failed}}),
    do: :release_failed

  def row_stage(%{status: :failed}), do: :verify_failed
  def row_stage(%{status: :released, verification_state: :satisfied}), do: :verified
  def row_stage(%{status: :released}), do: :no_verifier
  def row_stage(_row), do: :queued_for_contact

  defp end_reason(request, :canceled) do
    case request.metadata["cancellation"]["reason"] do
      "aborted: " <> _ -> :aborted
      "release_basis_changed" -> :release_basis_changed
      # E2 (#546): a lane draining itself found a withdrawal its GO hadn't seen.
      "model_approval_withdrawn_after_go" -> :model_approval_withdrawn_after_go
      "earlier_command_failed" <> _ -> :earlier_command_failed
      "expired" -> :expired
      # DECISIONS #65: a catalog change set canceled it before release.
      "catalog_changed" <> _ -> :catalog_changed
      # L22: its spacecraft was archived before it released; it never goes out.
      "spacecraft_archived" -> :spacecraft_archived
      _other -> :canceled
    end
  end

  defp end_reason(_request, :excluded), do: :excluded_at_review
  defp end_reason(_request, :rejected), do: :rejected
  defp end_reason(_request, _stage), do: nil

  # The earlier member whose failure stopped this one (stop on failure per target).
  defp caused_by(request) do
    case request.metadata["cancellation"]["reason"] do
      "earlier_command_failed: " <> id -> id
      _other -> nil
    end
  end

  defp target_stage([]), do: :excluded

  defp target_stage(members) do
    case Enum.find(members, &(&1.stage not in @finished)) do
      nil -> List.last(members).stage
      unfinished -> unfinished.stage
    end
  end
end
