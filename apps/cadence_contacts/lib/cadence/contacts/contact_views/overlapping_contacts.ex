defmodule Cadence.Contacts.ContactViews.OverlappingContacts do
  @moduledoc """
  A mission's live (scheduled or realized) contacts whose window overlaps a time range, earliest
  first and bounded however large the plan: the `mission_runtime` item's next pass (U91).
  """

  import Ecto.Query

  alias Cadence.Contacts.Schedule.ContactStore.ScheduledContactRow
  alias Cadence.Contacts.Schedule.Contracts.ScheduledContact
  alias Cadence.Platform.Repo

  @spec list(binary(), binary(), DateTime.t(), DateTime.t(), pos_integer()) ::
          [ScheduledContact.t()]
  def list(organization_id, mission_id, %DateTime{} = from, %DateTime{} = to, limit \\ 10) do
    ScheduledContactRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state in ["scheduled", "realized"] and row.starts_at < ^to and
        (is_nil(row.ends_at) or row.ends_at > ^from)
    )
    |> order_by([row], asc: row.starts_at, asc: row.scheduled_contact_id)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end

  @doc """
  The live contacts that can contend with any of `windows` (`[{starts_at, ends_at | nil}]`): one
  statement, the windows joined as a set (`unnest`), so what is read is the contacts at the same
  time as a window and not the span between the first and the last (QA-2215). A contact with no end
  is open from its start on, so it counts when it starts within `margin_s` before a window; a
  window with no end reaches `margin_s` after its start. Earliest first, each contact once; no cap,
  since the set is the windows' own concurrency.
  """
  @spec around(binary(), binary(), [{DateTime.t(), DateTime.t() | nil}], pos_integer()) ::
          [ScheduledContact.t()]
  def around(_organization_id, _mission_id, [], _margin_s), do: []

  def around(organization_id, mission_id, windows, margin_s) when is_list(windows) do
    windows = Enum.uniq(windows)
    starts = Enum.map(windows, fn {at, _ends} -> DateTime.to_naive(at) end)
    ends = Enum.map(windows, fn {_at, ends} -> ends && DateTime.to_naive(ends) end)

    from(row in ScheduledContactRow,
      join:
        w in fragment(
          "SELECT * FROM unnest(?::timestamp[], ?::timestamp[]) AS w(starts_at, ends_at)",
          ^starts,
          ^ends
        ),
      on:
        row.starts_at <
          coalesce(
            w.ends_at,
            fragment("? + make_interval(secs => ?::integer)", w.starts_at, ^margin_s)
          ) and
          ((not is_nil(row.ends_at) and row.ends_at > w.starts_at) or
             (is_nil(row.ends_at) and
                row.starts_at >=
                  fragment("? - make_interval(secs => ?::integer)", w.starts_at, ^margin_s))),
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.lifecycle_state in ["scheduled", "realized"],
      distinct: [asc: row.starts_at, asc: row.scheduled_contact_id],
      order_by: [asc: row.starts_at, asc: row.scheduled_contact_id]
    )
    |> Repo.all()
    |> Enum.map(&ScheduledContactRow.to_domain/1)
  end
end
