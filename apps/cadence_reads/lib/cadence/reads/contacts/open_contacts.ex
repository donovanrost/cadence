defmodule Cadence.Reads.Contacts.OpenContacts do
  @moduledoc """
  A booked pass's realized contact in any state, for the pass detail (U50's second connections
  on the pass). The open ones, for the uplink block, are `Cadence.Control.Schedule.list_open_contacts/2`.
  """

  import Ecto.Query

  alias Cadence.Control.Schedule.ContactStore.RealizedContactRow
  alias Cadence.Control.Schedule.Contracts.RealizedContact
  alias Cadence.Platform.Repo

  @spec latest_for_scheduled(binary(), binary(), binary() | nil) :: RealizedContact.t() | nil
  def latest_for_scheduled(_org, _mission, nil), do: nil

  def latest_for_scheduled(org, mission, scheduled_contact_id) do
    RealizedContactRow
    |> where(
      [row],
      row.organization_id == ^org and row.mission_id == ^mission and
        row.scheduled_contact_id == ^scheduled_contact_id
    )
    |> order_by([row], desc_nulls_last: row.realized_at, desc: row.realized_contact_id)
    |> limit(1)
    |> Repo.one()
    |> case do
      nil -> nil
      row -> RealizedContactRow.to_domain(row)
    end
  end
end
