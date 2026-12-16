defmodule Cadence.GroundNetwork.MissionProviders.Contracts.ArchiveListener do
  @moduledoc """
  What another area does with the reservations of a mission provider being archived.

  Ground network owns the provider; Contacts owns the reservations and implements this behaviour.
  `prepare/3` runs inside the archive transaction, `contacts_archived/1` after it commits. Both
  are called synchronously, in the archiving process.

  Inversion (DEC-SP-4): config :cadence_ground_network, :archive_listener
  """

  @doc "Inspects or abandons live reservations while the archive lock is held."
  @callback prepare(provider :: struct(), leave_live? :: boolean(), audit :: map()) ::
              {:ok, {[binary()], list()}} | {:error, term()}

  @doc "After the archive commits: notify the scheduler and hand stopped contacts to settlement."
  @callback contacts_archived(contacts :: list()) :: :ok
end
