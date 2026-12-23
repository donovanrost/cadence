defmodule Cadence.Commanding.CommandGroupViews.WithdrawnAfterGo do
  @moduledoc """
  Which targets of a group are on a withdrawn model approval its GO didn't know about (E2, #546;
  the release panel's caution). The same comparison the unattended release refuses on
  (`Commanding.release_command_queue_entry/6`): a target is flagged when its craft's active
  generation runs a withdrawn revision and a member still waiting for its contact has an approval
  row that recorded a different withdrawal (or none, or predates the record).

  Computed once per group read, from one `Fleet.ModelPromotion.WithdrawnPins.for_spacecraft/3` over the group's
  craft, one read of the waiting members of the targets on a withdrawn craft (`MemberStages.waiting/4`)
  and one of their approval rows: a fixed number of queries for any number of targets. Each target row
  carries `withdrawn_after_go` (nil, or `%{revision_id,
  decision: %{kind, by, at, reason}}`, `by` being the `ActorRef` actor document `{kind, id, name}` or nil with no decider, as the workspace's `approval_withdrawn` has it), and the group gets a summary over every
  target, not a page: `%{count, latest}` (the newest decision by `at`), or nil.
  """

  alias Cadence.Commanding.CommandGroupViews.{MemberStages, Rows}
  alias Cadence.Fleet.ModelPromotion

  @type flag :: %{revision_id: binary(), decision: map()}
  @type summary :: %{count: pos_integer(), latest: flag()} | nil

  @doc """
  The flags of `group`'s targets, `%{target_index => flag}` (only flagged targets), and the summary
  over every flagged one. Only the targets on a withdrawn craft are looked at: their waiting
  members and those members' approval rows, however large the group.
  """
  @spec for_group(binary(), binary(), map()) :: {%{integer() => flag()}, summary()}
  def for_group(org, mission, group) do
    flags = flags(org, mission, group, group.targets)
    {flags, summary(Map.values(flags))}
  end

  @doc """
  `for_group/3`'s flags for `targets` only (a page of them), without looking at the rest of the
  group: `%{target_index => flag}`.
  """
  @spec flags(binary(), binary(), map(), [map()]) :: %{integer() => flag()}
  def flags(org, mission, group, targets) do
    pins = ModelPromotion.withdrawn_pins(org, mission, Enum.map(targets, & &1["spacecraft_id"]))

    if pins == %{} do
      %{}
    else
      pinned = Enum.filter(targets, &Map.has_key?(pins, &1["spacecraft_id"]))
      waiting = MemberStages.waiting(org, mission, group, Enum.map(pinned, & &1["index"]))
      seen = Rows.withdrawn_seen_for(org, mission, Enum.map(waiting, &elem(&1, 1)))
      waiting_by_target = Enum.group_by(waiting, &elem(&1, 0), &elem(&1, 1))

      for target <- pinned,
          flag =
            flag(
              pins[target["spacecraft_id"]],
              Map.get(waiting_by_target, target["index"], []),
              seen
            ),
          into: %{},
          do: {target["index"], flag}
    end
  end

  # Flagged when a member still waiting for its contact has an approval row that recorded a
  # different withdrawal (or none, or predates the record).
  defp flag(pin, waiting_ids, seen) do
    if Enum.any?(waiting_ids, &(Map.get(seen, &1, :unrecorded) != pin.hold_basis)) do
      %{
        revision_id: pin.revision_id,
        decision: %{
          kind: pin.decision.kind,
          by: pin.decision.by,
          at: pin.decision.at,
          reason: pin.decision.reason
        }
      }
    end
  end

  defp summary([]), do: nil

  defp summary(flags),
    do: %{count: length(flags), latest: Enum.max_by(flags, & &1.decision.at, DateTime)}
end
