defmodule Cadence.Control.Bookings do
  @moduledoc """
  Control's boundary for provider bookings: reservations, their changes and resolutions, single
  bookings, uplink legs and the booking commands of the pass console. It calls only `Schedule`.
  """

  alias Cadence.Control.Bookings.{
    BookingResolutions,
    ProviderBooking,
    ProviderChangeApprovals,
    ProviderReservationChanges,
    ProviderReservationReconciler,
    ProviderReservations,
    ScheduleCommands,
    SingleBookings,
    UplinkLegs
  }

  alias Cadence.Control.Bookings.Contracts.{BookingResolution, ProviderReservation}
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

  @doc "The offer keys with a bookable primary uplink; see `UplinkLegs.booking_keys/3`."
  def uplink_booking_keys(organization_id, mission_id, offer_keys),
    do: UplinkLegs.booking_keys(organization_id, mission_id, offer_keys)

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
end
