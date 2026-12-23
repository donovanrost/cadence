defmodule Cadence.Repo.Migrations.CommandQueueEntriesRequestIndex do
  @moduledoc """
  R38: the queue entries of a request by its id. A command group's member stages
  (`CommandGroupViews.MemberStages`) read each member's latest entry; the table was indexed by
  lane only, so the lookup scanned the lane's entries.
  """
  use Ecto.Migration

  def change do
    create(
      index(:command_queue_entries, [:organization_id, :mission_id, :command_request_id],
        prefix: "commanding",
        name: :command_queue_entries_request_idx
      )
    )
  end
end
