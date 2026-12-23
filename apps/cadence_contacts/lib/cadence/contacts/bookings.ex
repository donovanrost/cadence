defmodule Cadence.Contacts.Bookings do
  @moduledoc """
  Control's boundary for provider bookings: reservations, their changes and resolutions, single
  bookings, uplink legs and the booking commands of the pass console. It calls only `Schedule`.
  """

  alias Cadence.Contacts.Bookings.{
    BookingResolutions,
    ProviderArchives,
    ProviderBooking,
    ProviderChangeApprovals,
    ProviderReservationChanges,
    ProviderReservationReconciler,
    ProviderReservations,
    ScheduleCommands,
    SingleBookings,
    UplinkLegs
  }

  alias Cadence.Contacts.Bookings.SingleBookings.Occupancy

  alias Cadence.Contacts.Bookings.Contracts.{BookingResolution, ProviderReservation}
  alias Cadence.Contacts.Schedule.Contracts.RealizedContact
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Platform.ResolutionEvidence

  @doc "Reviews a scoped provider reservation before resolving its uncertain outcome."
  def review_provider_reservation_resolution(%Scope{} = scope, mission, id) do
    with :ok <-
           Policy.authorize(scope, :resolve_provider_reservation, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }) do
      ProviderReservations.review_resolution(scope.organization_id, mission, id)
    end
  end

  @doc "Records evidence on the original reservation without resubmitting to the provider."
  def resolve_provider_reservation(%Scope{} = scope, mission, id, attrs) do
    with :ok <-
           Policy.authorize(scope, :resolve_provider_reservation, %{
             organization_id: scope.organization_id,
             mission_id: mission
           }),
         {:ok, evidence} <- ResolutionEvidence.new(Scope.audit_actor(scope), attrs) do
      ProviderReservations.resolve_attempt(scope.organization_id, mission, id, evidence)
    end
  end

  # -- What the read side and the console use ----------------------------------------------
  # One-line forwards: the screens and the attention sources read through these, never through
  # the modules behind them.

  @doc "One provider reservation inside an organization and mission."
  @spec fetch_provider_reservation(binary(), binary(), binary()) ::
          {:ok, ProviderReservation.t()} | {:error, :provider_reservation_not_found}
  def fetch_provider_reservation(organization_id, mission_id, provider_reservation_id),
    do: ProviderReservations.fetch(organization_id, mission_id, provider_reservation_id)

  @doc "Approves a provider's change to a booked pass; see `ProviderChangeApprovals.approve/5`."
  def approve_provider_change(scope, change_id, proposal_hash, reason, opts \\ []),
    do: ProviderChangeApprovals.approve(scope, change_id, proposal_hash, reason, opts)

  @doc "Rejects a provider's change to a booked pass; see `ProviderChangeApprovals.reject/5`."
  def reject_provider_change(scope, change_id, proposal_hash, reason, opts \\ []),
    do: ProviderChangeApprovals.reject(scope, change_id, proposal_hash, reason, opts)

  @doc "Acknowledges a provider's change to a booked pass; see `ProviderChangeApprovals.acknowledge/5`."
  def acknowledge_provider_change(scope, change_id, proposal_hash, reason, opts \\ []),
    do: ProviderChangeApprovals.acknowledge(scope, change_id, proposal_hash, reason, opts)

  @doc "The recorded decision on one provider change."
  def fetch_provider_change_approval(organization_id, provider_reservation_change_id),
    do: ProviderChangeApprovals.fetch(organization_id, provider_reservation_change_id)

  @doc "Whether a reservation's pass has ended at `now` (the rule that closes its open decisions)."
  @spec provider_pass_ended?(map(), DateTime.t()) :: boolean()
  def provider_pass_ended?(reservation, %DateTime{} = now),
    do: ProviderReservationChanges.pass_ended?(reservation, now)

  @doc "Whether the booking's uplink leg was dropped; see `UplinkLegs.dropped?/1`."
  @spec uplink_leg_dropped?(ProviderReservation.t()) :: boolean()
  def uplink_leg_dropped?(%ProviderReservation{} = reservation),
    do: UplinkLegs.dropped?(reservation)

  @doc "The dropped uplink legs among the reservations; see `UplinkLegs.drops/3`."
  def uplink_leg_drops(organization_id, mission_id, reservation_ids),
    do: UplinkLegs.drops(organization_id, mission_id, reservation_ids)

  @doc "The offer keys with a bookable primary uplink; see `UplinkLegs.booking_keys/4`."
  def uplink_booking_keys(organization_id, mission_id, offer_keys, opts \\ []),
    do: UplinkLegs.booking_keys(organization_id, mission_id, offer_keys, opts)

  @doc "A booking command of the pass console (`search`, `reserve`, `cancel`)."
  def execute_schedule_command(scope, mission_id, action, input),
    do: ScheduleCommands.execute(scope, mission_id, action, input)

  @doc "Offers for a single booking; see `SingleBookings.search/4`."
  def search_single_bookings(scope, mission_id, params, opts \\ []),
    do: SingleBookings.search(scope, mission_id, params, opts)

  @doc "The uplink routes a spacecraft can be booked on; see `SingleBookings.routes/3`."
  def single_booking_routes(scope, mission_id, spacecraft_id),
    do: SingleBookings.routes(scope, mission_id, spacecraft_id)

  @doc "Reserves one searched offer; see `SingleBookings.reserve/3`."
  def reserve_single_booking(scope, mission_id, params),
    do: SingleBookings.reserve(scope, mission_id, params)

  @doc "Records an operator's resolution of an unconfirmed booking; see `BookingResolutions.record/3`."
  @spec record_booking_resolution(map(), ProviderReservation.t(), map()) ::
          {:ok, BookingResolution.t()} | {:error, term()}
  def record_booking_resolution(item, %ProviderReservation{} = reservation, attrs),
    do: BookingResolutions.record(item, reservation, attrs)

  @doc "The resolution recorded for a plan execution item, if any."
  @spec booking_resolution_for_item(binary()) :: BookingResolution.t() | nil
  def booking_resolution_for_item(item_id), do: BookingResolutions.for_item(item_id)

  @doc "Records the provider's answer to the cancel of a booking marked not booked."
  @spec record_booking_cancel_result(binary(), term()) :: BookingResolution.t()
  def record_booking_cancel_result(resolution_id, canceled),
    do: BookingResolutions.record_cancel_result(resolution_id, canceled)

  @doc "Reads the provider's current answer for a reservation; see `ProviderReservationReconciler.reconcile_reservation/2`."
  def reconcile_provider_reservation(reservation, opts \\ []),
    do: ProviderReservationReconciler.reconcile_reservation(reservation, opts)

  @doc "Marks a reservation as booked by an operator's word and materializes its contact (#53)."
  @spec attest_provider_booking(ProviderReservation.t(), map()) :: {:ok, map()} | {:error, term()}
  def attest_provider_booking(reservation, document),
    do: ProviderReservations.attest_booking(reservation, document)

  @doc "Marks a reservation with an operator resolution; its lifecycle is unchanged (#53)."
  @spec put_operator_resolution(ProviderReservation.t(), map()) ::
          {:ok, ProviderReservation.t()} | {:error, term()}
  def put_operator_resolution(reservation, document),
    do: ProviderReservations.put_operator_resolution(reservation, document)

  @doc "Sends the provider cancel for a booking; see `ProviderBooking.cancel/4`."
  def cancel_provider_booking(organization_id, mission_id, provider_reservation_id, opts \\ []),
    do: ProviderBooking.cancel(organization_id, mission_id, provider_reservation_id, opts)

  @doc """
  The station the booking behind a realized contact was made at, or nil: the accepted snapshot,
  else the provider's confirmed one, else the reservation's metadata. Asked lazily by the runtime
  handoff when the contact itself names no ground station.
  """
  @spec booked_ground_station_ref(RealizedContact.t()) :: binary() | nil
  def booked_ground_station_ref(%RealizedContact{
        organization_id: org,
        mission_id: mission,
        scheduled_contact_id: scheduled_id,
        metadata: %{"provider_reservation_id" => reservation_id}
      })
      when is_binary(scheduled_id) and is_binary(reservation_id) do
    case ProviderReservations.fetch(org, mission, reservation_id) do
      {:ok, %ProviderReservation{scheduled_contact_id: ^scheduled_id} = booking} ->
        (booking.cadence_accepted_snapshot_document || %{})["ground_station_ref"] ||
          (booking.provider_confirmed_snapshot_document || %{})["ground_station_ref"] ||
          booking.metadata["ground_station_ref"]

      _missing ->
        nil
    end
  end

  def booked_ground_station_ref(%RealizedContact{}), do: nil

  @doc "Reserves a pass with a provider; see `ProviderBooking.reserve/5`."
  def reserve_provider_booking(organization_id, mission_id, provider_id, attrs, opts \\ []),
    do: ProviderBooking.reserve(organization_id, mission_id, provider_id, attrs, opts)

  @doc "The uplink leg to request with a booking; see `UplinkLegs.for_booking/5,6`."
  def uplink_leg_for_booking(
        organization_id,
        mission_id,
        spacecraft_id,
        station_ref,
        provider_id
      ),
      do:
        UplinkLegs.for_booking(
          organization_id,
          mission_id,
          spacecraft_id,
          station_ref,
          provider_id
        )

  @doc "`uplink_leg_for_booking/5` with the caller's preloaded station index."
  def uplink_leg_for_booking(
        organization_id,
        mission_id,
        spacecraft_id,
        station_ref,
        provider_id,
        stations
      ),
      do:
        UplinkLegs.for_booking(
          organization_id,
          mission_id,
          spacecraft_id,
          station_ref,
          provider_id,
          stations
        )

  @doc "A provider reservation by the idempotency key of its request."
  @spec fetch_provider_reservation_by_idempotency_key(binary(), binary(), binary(), binary()) ::
          {:ok, ProviderReservation.t()} | {:error, :provider_reservation_not_found}
  def fetch_provider_reservation_by_idempotency_key(org, mission, provider_id, key),
    do: ProviderReservations.fetch_by_idempotency_key(org, mission, provider_id, key)

  @doc "The words a plan item shows for its reservations; see `ProviderReservations.booking_display_fields/3`."
  def booking_display_fields(org, mission, ids),
    do: ProviderReservations.booking_display_fields(org, mission, ids)

  @doc "A planning run's fixed occupancy; see `SingleBookings.Occupancy.document/3`."
  def single_booking_occupancy_document(organization_id, mission_id, attrs),
    do: Occupancy.document(organization_id, mission_id, attrs)

  @doc "Live single bookings overlapping `[from, to)`; see `SingleBookings.Occupancy.live/4`."
  def single_booking_occupancy(organization_id, mission_id, from, to),
    do: Occupancy.live(organization_id, mission_id, from, to)

  @doc "The passes live at `now` on these missions; see `ProviderReservations.live_on/2`."
  @spec provider_reservations_live_on([binary()], DateTime.t()) :: [struct()]
  def provider_reservations_live_on(mission_ids, %DateTime{} = now),
    do: ProviderReservations.live_on(mission_ids, now)

  @doc "Providers' abandoned passes after an archive; see `ProviderArchives.abandoned_groups/3`."
  def abandoned_provider_groups(organization_id, mission_id, now),
    do: ProviderArchives.abandoned_groups(organization_id, mission_id, now)

  @doc "Providers with an abandonment whose window is still open."
  def abandoned_provider_count(organization_id, mission_id, now),
    do: ProviderArchives.abandoned_provider_count(organization_id, mission_id, now)

  @doc "Abandonments whose windows ended within the fade-out period."
  def expired_provider_abandonments(organization_id, mission_id, since, now),
    do: ProviderArchives.expired_abandonments(organization_id, mission_id, since, now)
end
