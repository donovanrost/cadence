defmodule Cadence.Contacts.Schedule.OpenContacts do
  @moduledoc """
  A mission's open realized contacts (`defined` or `active`: a named release may still target
  them), for the console's uplink block (api U46): which contact a booked pass realized, and the
  live hand-started contacts (no scheduled contact).
  """

  import Ecto.Query

  alias Cadence.Contacts.Schedule.ContactStore.RealizedContactRow
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Platform.Repo

  @open [:defined, :active]

  @doc "The lifecycle states of an open contact: the one definition of \"a release may still target it\"."
  @spec states() :: [:defined | :active]
  def states, do: @open

  @spec list(binary(), binary()) :: [RealizedContact.t()]
  def list(org, mission) when is_binary(org) and is_binary(mission) do
    RealizedContactRow
    |> where(
      [row],
      row.organization_id == ^org and row.mission_id == ^mission and
        row.lifecycle_state in ^Enum.map(@open, &Atom.to_string/1)
    )
    |> Repo.all()
    |> Enum.map(&RealizedContactRow.to_domain/1)
  end
end
