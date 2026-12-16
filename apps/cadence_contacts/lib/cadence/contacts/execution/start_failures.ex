defmodule Cadence.Contacts.Execution.StartFailures do
  @moduledoc """
  Records a realized contact's failed start on the contact and tells the Now queue. The value
  (the failure's shape, its classification, the metadata patch) is
  `Contracts.ContactStartFailure`; this module is the part that writes and publishes.
  """

  alias Cadence.Contacts.Schedule.ContactStore
  alias Cadence.Contacts.Schedule.Contracts.{ContactStartFailure, RealizedContact}
  alias Cadence.Platform.ScopedReadUpdates

  @doc "Records a failed start attempt on the contact and tells the Now queue."
  @spec record(RealizedContact.t(), term(), DateTime.t()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def record(%RealizedContact{} = contact, error, %DateTime{} = at) do
    with {:ok, %RealizedContact{} = updated} <-
           ContactStore.update_realized_lifecycle(
             contact,
             contact.lifecycle_state,
             ContactStartFailure.failed(contact, error, at)
           ) do
      announce(updated)
      {:ok, updated}
    end
  end

  @doc "Tells the Now queue a contact that had failed to start has started."
  @spec announce_started(RealizedContact.t()) :: :ok
  def announce_started(%RealizedContact{} = contact) do
    if ContactStartFailure.open_failure(contact), do: announce(contact)
    :ok
  end

  defp announce(%RealizedContact{organization_id: org, mission_id: mission})
       when is_binary(org),
       do: ScopedReadUpdates.publish(:attention_changed, org, mission)

  defp announce(%RealizedContact{}), do: :ok
end
