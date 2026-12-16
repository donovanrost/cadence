defmodule Cadence.Contacts.Execution.CommandWindow do
  @moduledoc """
  Whether a realized contact may carry a command release now (director, P9CS night 11-14).

  Two ways a pass's command window is closed even though its contact is still `defined` or
  `active`:

  - **Outside the pass.** A command releases only between the scheduled contact's start and
    end. Until 11-14 a contact left `defined` after its pass (its runtime never started) was still
    a release target, so a queued command could have gone to a pass that had ended.
  - **The uplink leg was dropped.** A scheduled contact keeps the uplink path it was booked with
    (DECISIONS #46: contacts keep their snapshot). If an accepted provider change takes the
    booking's uplink leg out of `"included"`, the provider won't carry the uplink, so no command
    releases on that pass.

  A realized contact with no scheduled contact (started by hand) has no booked window. The lane
  dispatch never picks one (director, 11-14: an armed group releases by itself only into a
  scheduled pass); it takes a command only when an operator names it, and this check lets that
  through.
  """

  alias Cadence.Contacts.Schedule
  alias Cadence.Contacts.Schedule.ContactStore
  alias Cadence.Contacts.Schedule.OpenContacts

  alias Cadence.Contacts.Bookings.Contracts.ProviderReservation
  alias Cadence.Contacts.Schedule.Contracts.{RealizedContact, ScheduledContact}

  alias Cadence.Contacts.Bookings.ProviderReservations
  alias Cadence.Contacts.Bookings.UplinkLegs

  @doc """
  Whether the contact's lifecycle lets a release target it (`defined` or `active`, the one rule of
  `Schedule.OpenContacts.states/0`), or why not.
  """
  @spec ensure_releasable(RealizedContact.t()) ::
          :ok | {:error, {:realized_contact_not_releasable, binary(), atom()}}
  def ensure_releasable(%RealizedContact{lifecycle_state: state} = contact) do
    if state in OpenContacts.states(),
      do: :ok,
      else: {:error, {:realized_contact_not_releasable, contact.realized_contact_id, state}}
  end

  @type reason :: {:command_window_closed, binary(), :outside_pass | :uplink_leg_dropped}

  @spec check(binary(), binary(), RealizedContact.t(), DateTime.t()) :: :ok | {:error, reason()}
  def check(org, mission, %RealizedContact{} = contact, %DateTime{} = at) do
    with :ok <- within_pass(org, mission, contact, at) do
      uplink_leg(org, mission, contact)
    end
  end

  @doc """
  The realized contacts of a mission that may carry a release at `at`: `defined` or `active`, booked
  (a scheduled contact), and `check/4` passes. The same answer as `check/4` over each contact, from
  three reads however many contacts there are: the candidate contacts, their scheduled contacts and
  their reservations.
  """
  @spec candidates(binary(), binary(), DateTime.t()) :: [RealizedContact.t()]
  def candidates(org, mission, %DateTime{} = at) do
    case ContactStore.list_release_candidates(org, mission) do
      [] ->
        []

      contacts ->
        scheduled =
          ContactStore.fetch_scheduled_many(
            org,
            mission,
            Enum.map(contacts, & &1.scheduled_contact_id)
          )

        reservations =
          case Enum.flat_map(contacts, &reservation_ids/1) do
            [] -> %{}
            ids -> ProviderReservations.fetch_many(org, mission, ids)
          end

        Enum.filter(contacts, fn contact ->
          open_in_pass?(Map.get(scheduled, contact.scheduled_contact_id), at) and
            not leg_dropped?(contact, reservations)
        end)
    end
  end

  defp reservation_ids(%RealizedContact{metadata: %{"provider_reservation_id" => id}})
       when is_binary(id),
       do: [id]

  defp reservation_ids(%RealizedContact{}), do: []

  # A missing scheduled contact is open, as in `within_pass/4`.
  defp open_in_pass?(nil, _at), do: true

  defp open_in_pass?(%ScheduledContact{} = scheduled, at),
    do: started?(scheduled.starts_at, at) and not ended?(scheduled.ends_at, at)

  defp leg_dropped?(%RealizedContact{metadata: %{"provider_reservation_id" => id}}, reservations)
       when is_binary(id) do
    case Map.fetch(reservations, id) do
      {:ok, %ProviderReservation{} = reservation} -> UplinkLegs.dropped?(reservation)
      :error -> false
    end
  end

  defp leg_dropped?(%RealizedContact{}, _reservations), do: false

  defp within_pass(_org, _mission, %RealizedContact{scheduled_contact_id: nil}, _at), do: :ok

  defp within_pass(org, mission, %RealizedContact{} = contact, at) do
    case Schedule.fetch_scheduled_contact(org, mission, contact.scheduled_contact_id) do
      {:ok, scheduled} ->
        if started?(scheduled.starts_at, at) and not ended?(scheduled.ends_at, at),
          do: :ok,
          else: closed(contact, :outside_pass)

      {:error, _not_found} ->
        :ok
    end
  end

  defp started?(nil, _at), do: true
  defp started?(%DateTime{} = starts_at, at), do: DateTime.compare(starts_at, at) != :gt

  defp ended?(nil, _at), do: false
  defp ended?(%DateTime{} = ends_at, at), do: DateTime.compare(ends_at, at) != :gt

  # The booking's current, accepted terms decide (Contacts.UplinkLegs.dropped?/1).
  defp uplink_leg(
         org,
         mission,
         %RealizedContact{metadata: %{"provider_reservation_id" => id}} = c
       )
       when is_binary(id) do
    case ProviderReservations.fetch(org, mission, id) do
      {:ok, %ProviderReservation{} = reservation} ->
        if UplinkLegs.dropped?(reservation),
          do: closed(c, :uplink_leg_dropped),
          else: :ok

      {:error, _not_found} ->
        :ok
    end
  end

  defp uplink_leg(_org, _mission, %RealizedContact{}), do: :ok

  defp closed(%RealizedContact{realized_contact_id: id}, why),
    do: {:error, {:command_window_closed, id, why}}
end
