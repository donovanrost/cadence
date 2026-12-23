defmodule Cadence.Contacts.Schedule.HealthSample do
  @moduledoc """
  What the mission health sampler (Workspace) needs of a mission's contacts, read bounded.

  It never loads a mission's contacts: the sampler records how many live contacts expect
  telemetry downlink right now and the delay between the start
  of a booked pass and its realization for the realizations since a time (a window the sampler
  already dedups over). Three statements, each by an index of the mission: the open contacts by
  state, the newest realizations by `(mission_id, realized_at)`, and a scheduled contact by its
  scope key, so the cost is the open set and the window, not the mission's history.
  """

  import Ecto.Query

  alias Cadence.Contacts.Schedule.ContactStore.{RealizedContactRow, ScheduledContactRow}
  alias Cadence.Platform.Repo

  @type realization :: %{
          realized_contact_id: binary(),
          realized_at: DateTime.t(),
          scheduled_starts_at: DateTime.t()
        }

  @type t :: %{
          expected_live_downlink: non_neg_integer(),
          realizations: [realization()]
        }

  @doc """
  The sample of `mission_id`: `expected_live_downlink` counts the active live contacts that intend
  `telemetry_downlink`; `realizations` are the contacts realized at or after `since` from a
  booked pass that still exists, with the pass's start.
  """
  @spec load(binary(), DateTime.t()) :: t()
  def load(mission_id, %DateTime{} = since) when is_binary(mission_id) do
    %{
      expected_live_downlink: expected_live_downlink(mission_id),
      realizations: realizations(mission_id, since)
    }
  end

  defp expected_live_downlink(mission_id) do
    RealizedContactRow
    |> where(
      [row],
      row.mission_id == ^mission_id and row.lifecycle_state == "active" and
        row.clock_mode == "live" and "telemetry_downlink" in row.contact_intents
    )
    |> select([row], count(row.realized_contact_id))
    |> Repo.one()
  end

  defp realizations(mission_id, since) do
    RealizedContactRow
    |> join(:inner, [realized], scheduled in ScheduledContactRow,
      on:
        scheduled.mission_id == realized.mission_id and
          scheduled.scheduled_contact_id == realized.scheduled_contact_id
    )
    |> where(
      [realized, _scheduled],
      realized.mission_id == ^mission_id and realized.realized_at >= ^since
    )
    |> order_by([realized, _scheduled],
      asc: realized.realized_at,
      asc: realized.realized_contact_id
    )
    |> select([realized, scheduled], %{
      realized_contact_id: realized.realized_contact_id,
      realized_at: realized.realized_at,
      scheduled_starts_at: scheduled.starts_at
    })
    |> Repo.all()
  end
end
