defmodule Cadence.Commanding.Queue.HealthSample do
  @moduledoc """
  What the mission health sampler (Workspace) needs of a mission's command queue, read bounded.

  It never loads the queue: the sampler records how many entries are pending, how long the
  oldest eligible one has waited, and each entry's deadline outcome once. So the statements are
  the pending count and the oldest eligible enqueue time (the open set, `command_queue_entries_open_idx`),
  and the entries with a deadline that can still produce an outcome: the pending ones that have
  expired, and the released ones enqueued since a time (a window the sampler already dedups over,
  `command_queue_entries_enqueued_at_idx`). The cost is the open set and the window, not the
  mission's command history.
  """

  import Ecto.Query

  alias Cadence.Commanding.Queue.CommandQueueEntryRow
  alias Cadence.Platform.Repo

  @type deadline :: %{
          command_queue_entry_id: binary(),
          lifecycle_state: :pending | :released,
          expires_at: DateTime.t()
        }

  @type t :: %{
          pending: non_neg_integer(),
          oldest_eligible_enqueued_at: DateTime.t() | nil,
          deadlines: [deadline()]
        }

  @doc """
  The sample of the queue at `now`. `deadlines` are the pending entries whose `expires_at` has
  passed and the released entries with an `expires_at` that were enqueued at or after `since`.
  """
  @spec load(binary(), binary(), DateTime.t(), DateTime.t()) :: t()
  def load(organization_id, mission_id, %DateTime{} = now, %DateTime{} = since)
      when is_binary(organization_id) and is_binary(mission_id) do
    %{
      pending: pending(organization_id, mission_id),
      oldest_eligible_enqueued_at: oldest_eligible(organization_id, mission_id, now),
      deadlines: deadlines(organization_id, mission_id, now, since)
    }
  end

  defp scoped(organization_id, mission_id) do
    where(
      CommandQueueEntryRow,
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
  end

  defp pending(organization_id, mission_id) do
    organization_id
    |> scoped(mission_id)
    |> where([row], row.lifecycle_state == "pending")
    |> select([row], count(row.command_queue_entry_id))
    |> Repo.one()
  end

  defp oldest_eligible(organization_id, mission_id, now) do
    organization_id
    |> scoped(mission_id)
    |> where([row], row.lifecycle_state == "pending")
    |> where([row], is_nil(row.not_before) or row.not_before <= ^now)
    |> select([row], min(row.enqueued_at))
    |> Repo.one()
  end

  defp deadlines(organization_id, mission_id, now, since) do
    organization_id
    |> scoped(mission_id)
    |> where([row], not is_nil(row.expires_at))
    |> where(
      [row],
      (row.lifecycle_state == "pending" and row.expires_at <= ^now) or
        (row.lifecycle_state == "released" and row.enqueued_at >= ^since)
    )
    |> order_by([row], asc: row.enqueued_at, asc: row.command_queue_entry_id)
    |> select([row], %{
      command_queue_entry_id: row.command_queue_entry_id,
      lifecycle_state: row.lifecycle_state,
      expires_at: row.expires_at
    })
    |> Repo.all()
    |> Enum.map(&%{&1 | lifecycle_state: String.to_existing_atom(&1.lifecycle_state)})
  end
end
