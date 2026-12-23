defmodule Cadence.Repo.Migrations.CommandGroupReadIndexes do
  @moduledoc """
  R81 (QA-2208, QA-2209): an index for the two group reads that had none.

    * `command_groups_mission_requested_idx`: the Commands list orders a mission's groups by
      `(requested_at, command_group_id)`, either way, and pages by that key; only `(mission_id,
      state)` existed, so every page read and sorted the mission's groups.
    * `command_group_events_mission_kind_at_idx`: the `expired_group` attention source reads a
      mission's events of one kind since a time; only `(command_group_id, at)` existed, so it read
      every event of the mission.
  """
  use Ecto.Migration

  def change do
    create(
      index(:command_groups, [:organization_id, :mission_id, :requested_at, :command_group_id],
        prefix: "commanding",
        name: :command_groups_mission_requested_idx
      )
    )

    create(
      index(:command_group_events, [:organization_id, :mission_id, :kind, :at],
        prefix: "commanding",
        name: :command_group_events_mission_kind_at_idx
      )
    )
  end
end
