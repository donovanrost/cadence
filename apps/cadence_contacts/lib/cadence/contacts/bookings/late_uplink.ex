defmodule Cadence.Contacts.Bookings.LateUplink do
  @moduledoc """
  An operator attested a booking (DECISIONS #53), so its contact was scheduled downlink-only
  ("uplink unconfirmed"). When the provider later confirms the booking **including** its uplink
  leg, the contact gains the uplink path and `:command_window` as a new revision (#55), but only
  before AOS. After AOS the confirmation is recorded and the contact is left as it flew.

  This is D1's evidence (#46) arriving late for the same booking, not a policy change.
  """

  alias Cadence.Contacts.Schedule

  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation
  alias Cadence.Contacts.Bookings.UplinkLegs
  alias Cadence.Contacts.Schedule.ContactChanges
  alias Cadence.Contacts.Schedule.Contracts.ScheduledContact

  @doc """
  `{:ok, :revised | :after_aos | :not_applicable}`. `:not_applicable` when the confirmation
  doesn't include uplink service, or the contact already has its command window or isn't
  scheduled. Option `:now`.
  """
  @spec revise(ProviderReservation.t(), keyword()) ::
          {:ok, :revised | :after_aos | :not_applicable} | {:error, term()}
  def revise(%ProviderReservation{} = reservation, opts \\ []) do
    now = Keyword.get_lazy(opts, :now, &DateTime.utc_now/0)

    with {ids, refs, intents, metadata} <- UplinkLegs.scheduled_fields(reservation),
         true <- :command_window in intents,
         {:ok, %ScheduledContact{lifecycle_state: :scheduled} = contact} <-
           Schedule.fetch_scheduled_contact(
             reservation.organization_id,
             reservation.mission_id,
             reservation.scheduled_contact_id
           ),
         false <- :command_window in contact.contact_intents do
      if DateTime.compare(now, contact.starts_at) == :lt,
        do: apply_revision(contact, reservation, {ids, refs, metadata}, now),
        else: {:ok, :after_aos}
    else
      {:error, reason} -> {:error, reason}
      _not_applicable -> {:ok, :not_applicable}
    end
  end

  defp apply_revision(contact, reservation, fields, now) do
    ContactChanges.revise_uplink(
      contact,
      fields,
      %{
        "kind" => "uplink_confirmed",
        "provider_reservation_id" => reservation.provider_reservation_id,
        "provider_revision" => reservation.provider_revision
      },
      "provider:#{reservation.provider_id}",
      now
    )
  end
end
