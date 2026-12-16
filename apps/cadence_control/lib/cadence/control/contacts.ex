defmodule Cadence.Control.Contacts do
  @moduledoc """
  Control's boundary for contacts: scheduled and realized contacts and their lifecycle, the
  reconciler's wakeups and provider reservation resolution.

  What control runs against, the exact runtime spec handed to data, is
  `Cadence.Control.Schedule.Runtime`.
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

  alias Cadence.Control.Execution.{CommandWindow, ContactLifecycle, ProviderArchiveReservations}

  alias Cadence.Control.Schedule.{
    ContactRuntimeConfig,
    ContactStore,
    OpenContacts,
    Runtime,
    ScheduledContactRevisions,
    Scheduler,
    SchedulerReadModel
  }

  alias Cadence.Control.Settlement.{
    AttentionActions,
    JournalReclaim,
    ListenerRefusals,
    ScidMismatch
  }

  alias Cadence.Control.Bookings.Contracts.{BookingResolution, ProviderReservation}
  alias Cadence.Control.Schedule.Contracts.{ContactAction, RealizedContact, ScheduledContact}

  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Missions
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

  @doc """
  Whether a command may release over `contact` at `at`: inside its booked pass, with the uplink leg
  the booking was made with. `{:error, {:command_window_closed, contact_id, why}}` says why not. A
  contact started by hand has no booked window and is open.
  """
  @spec command_window(binary(), binary(), RealizedContact.t(), DateTime.t()) ::
          :ok | {:error, CommandWindow.reason()}
  def command_window(organization_id, mission_id, %RealizedContact{} = contact, %DateTime{} = at),
    do: CommandWindow.check(organization_id, mission_id, contact, at)

  @doc """
  The mission's realized contacts a command may release over at `at`: `defined` or `active`, booked,
  with an open `command_window/4`. One batch of reads, the same set as asking about each contact.
  """
  @spec release_candidates(binary(), binary(), DateTime.t()) :: [RealizedContact.t()]
  def release_candidates(organization_id, mission_id, %DateTime{} = at),
    do: CommandWindow.candidates(organization_id, mission_id, at)

  @doc "Waits for in-flight contact scheduling before mission shutdown or reconfiguration."
  @spec await_scheduler_settled(GenServer.server()) :: {:ok, term()} | {:error, :noproc}
  def await_scheduler_settled(server) do
    case GenServer.whereis(server) do
      pid when is_pid(pid) -> Scheduler.await_settled(server)
      nil -> {:ok, :disabled}
    end
  end

  @spec persist_scheduled_contact(ScheduledContact.t()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def persist_scheduled_contact(%ScheduledContact{} = scheduled_contact) do
    with {:ok, prepared_scheduled_contact} <- ContactRuntimeConfig.prepare(scheduled_contact),
         :ok <- ContactRuntimeConfig.validate(prepared_scheduled_contact) do
      ContactStore.persist_scheduled(prepared_scheduled_contact)
    end
  end

  @spec persist_scheduled_contact(binary(), ScheduledContact.t()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def persist_scheduled_contact(organization_id, %ScheduledContact{} = scheduled_contact)
      when is_binary(organization_id) do
    with {:ok, scoped_scheduled_contact} <-
           put_organization_scope(scheduled_contact, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(
             scoped_scheduled_contact.organization_id,
             scoped_scheduled_contact.mission_id
           ) do
      persist_scheduled_contact(scoped_scheduled_contact)
    end
  end

  @spec fetch_scheduled_contact(binary(), binary()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def fetch_scheduled_contact(mission_id, scheduled_contact_id)
      when is_binary(mission_id) and is_binary(scheduled_contact_id) do
    ContactStore.fetch_scheduled(mission_id, scheduled_contact_id)
  end

  @spec fetch_scheduled_contact(binary(), binary(), binary()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def fetch_scheduled_contact(organization_id, mission_id, scheduled_contact_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(scheduled_contact_id) do
    ContactStore.fetch_scheduled(organization_id, mission_id, scheduled_contact_id)
  end

  @spec list_scheduled_contacts(binary()) :: [ScheduledContact.t()]
  def list_scheduled_contacts(mission_id) when is_binary(mission_id) do
    ContactStore.list_scheduled(mission_id)
  end

  @spec list_scheduled_contacts(binary(), binary()) :: [ScheduledContact.t()]
  def list_scheduled_contacts(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    ContactStore.list_scheduled(organization_id, mission_id)
  end

  @spec list_contact_actions(binary(), keyword()) :: [ContactAction.t()]
  def list_contact_actions(mission_id, opts \\ []) when is_binary(mission_id) and is_list(opts) do
    ContactStore.list_actions(mission_id, opts)
  end

  @spec list_contact_actions(binary(), binary(), keyword()) :: [ContactAction.t()]
  def list_contact_actions(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    ContactStore.list_actions(organization_id, mission_id, opts)
  end

  @spec persist_realized_contact(RealizedContact.t()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def persist_realized_contact(%RealizedContact{} = realized_contact) do
    ContactStore.persist_realized(realized_contact)
  end

  @spec persist_realized_contact(binary(), RealizedContact.t()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def persist_realized_contact(organization_id, %RealizedContact{} = realized_contact)
      when is_binary(organization_id) do
    with {:ok, scoped_realized_contact} <-
           put_organization_scope(realized_contact, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(
             scoped_realized_contact.organization_id,
             scoped_realized_contact.mission_id
           ) do
      persist_realized_contact(scoped_realized_contact)
    end
  end

  @spec fetch_realized_contact(binary(), binary()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def fetch_realized_contact(mission_id, realized_contact_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    ContactStore.fetch_realized(mission_id, realized_contact_id)
  end

  @spec fetch_realized_contact(binary(), binary(), binary()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def fetch_realized_contact(organization_id, mission_id, realized_contact_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(realized_contact_id) do
    ContactStore.fetch_realized(organization_id, mission_id, realized_contact_id)
  end

  @doc "`fetch_realized_contact/3` for many ids in one read: `%{realized_contact_id => contact}`."
  @spec fetch_realized_contacts(binary(), binary(), [binary()]) :: %{
          binary() => RealizedContact.t()
        }
  def fetch_realized_contacts(organization_id, mission_id, ids) do
    ContactStore.fetch_realized_many(organization_id, mission_id, ids)
  end

  @spec list_realized_contacts(binary()) :: [RealizedContact.t()]
  def list_realized_contacts(mission_id) when is_binary(mission_id) do
    ContactStore.list_realized(mission_id)
  end

  @spec list_realized_contacts(binary(), binary()) :: [RealizedContact.t()]
  def list_realized_contacts(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    ContactStore.list_realized(organization_id, mission_id)
  end

  @spec reconcile(DateTime.t()) :: {:ok, map()}
  def reconcile(%DateTime{} = reference_time) do
    ContactLifecycle.reconcile(reference_time)
  end

  @spec reconcile(binary(), DateTime.t()) :: {:ok, map()}
  def reconcile(mission_id, %DateTime{} = reference_time) when is_binary(mission_id) do
    ContactLifecycle.reconcile(mission_id, reference_time)
  end

  @spec next_contact_scheduler_wakeup(binary(), DateTime.t()) :: DateTime.t() | nil
  def next_contact_scheduler_wakeup(mission_id, %DateTime{} = reference_time)
      when is_binary(mission_id) do
    reference_time
    |> list_contact_scheduler_wakeups(mission_id)
    |> SchedulerReadModel.next_wakeup(mission_id)
  end

  @spec list_contact_scheduler_wakeups(DateTime.t()) :: [
          %{mission_id: binary(), wake_at: DateTime.t()}
        ]
  def list_contact_scheduler_wakeups(reference_time, mission_id \\ nil)

  def list_contact_scheduler_wakeups(%DateTime{} = reference_time, mission_id)
      when is_nil(mission_id) or is_binary(mission_id) do
    ContactStore.scheduler_wakeups(reference_time, mission_id)
  end

  @spec contact_scheduler_projection(binary()) :: %{
          scheduled_contacts: %{optional(binary()) => ScheduledContact.t()}
        }
  def contact_scheduler_projection(mission_id) when is_binary(mission_id) do
    ContactStore.scheduler_projection(mission_id)
  end

  @spec realize_scheduled_contact(binary(), binary(), keyword()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def realize_scheduled_contact(mission_id, scheduled_contact_id, opts \\ [])
      when is_binary(mission_id) and is_binary(scheduled_contact_id) and is_list(opts) do
    ContactLifecycle.realize_scheduled(mission_id, scheduled_contact_id, opts)
  end

  @spec realize_scheduled_contact(binary(), binary(), binary(), keyword()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def realize_scheduled_contact(organization_id, mission_id, scheduled_contact_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(scheduled_contact_id) and is_list(opts) do
    ContactLifecycle.realize_scheduled(
      organization_id,
      mission_id,
      scheduled_contact_id,
      opts
    )
  end

  @spec cancel_scheduled_contact(binary(), binary(), keyword()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def cancel_scheduled_contact(mission_id, scheduled_contact_id, opts \\ [])
      when is_binary(mission_id) and is_binary(scheduled_contact_id) and is_list(opts) do
    ContactLifecycle.cancel_scheduled(mission_id, scheduled_contact_id, opts)
  end

  @spec cancel_scheduled_contact(binary(), binary(), binary(), keyword()) ::
          {:ok, ScheduledContact.t()} | {:error, term()}
  def cancel_scheduled_contact(organization_id, mission_id, scheduled_contact_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(scheduled_contact_id) and is_list(opts) do
    ContactLifecycle.cancel_scheduled(
      organization_id,
      mission_id,
      scheduled_contact_id,
      opts
    )
  end

  @spec start_realized_contact(RealizedContact.t()) :: {:ok, pid()} | {:error, term()}
  def start_realized_contact(%RealizedContact{} = realized_contact) do
    ContactLifecycle.start_realized(realized_contact)
  end

  @spec start_realized_contact(binary(), binary()) :: {:ok, pid()} | {:error, term()}
  def start_realized_contact(mission_id, realized_contact_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    ContactLifecycle.start_realized(mission_id, realized_contact_id)
  end

  @spec start_realized_contact(binary(), binary(), binary(), map() | nil) ::
          {:ok, pid()} | {:error, term()}
  def start_realized_contact(organization_id, mission_id, realized_contact_id, started_by \\ nil)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(realized_contact_id) do
    ContactLifecycle.start_realized(organization_id, mission_id, realized_contact_id, started_by)
  end

  @spec end_realized_contact_early(binary(), binary(), keyword()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def end_realized_contact_early(mission_id, realized_contact_id, opts \\ [])
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_list(opts) do
    ContactLifecycle.end_realized_early(mission_id, realized_contact_id, opts)
  end

  @spec end_realized_contact_early(binary(), binary(), binary(), keyword()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def end_realized_contact_early(organization_id, mission_id, realized_contact_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(realized_contact_id) and is_list(opts) do
    ContactLifecycle.end_realized_early(
      organization_id,
      mission_id,
      realized_contact_id,
      opts
    )
  end

  @spec stop_realized_contact(binary(), binary()) :: :ok | {:error, term()}
  def stop_realized_contact(mission_id, realized_contact_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    ContactLifecycle.stop_realized(mission_id, realized_contact_id)
  end

  @spec stop_realized_contact(binary(), binary(), binary()) :: :ok | {:error, term()}
  def stop_realized_contact(organization_id, mission_id, realized_contact_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(realized_contact_id) do
    ContactLifecycle.stop_realized(organization_id, mission_id, realized_contact_id)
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

  @doc "Whether a contact that failed to start is missed; see `AttentionActions.start_window_state/3`."
  def contact_start_window_state(contact, reservation, now),
    do: AttentionActions.start_window_state(contact, reservation, now)

  @doc "How long a settled contact's journal stays on disk."
  @spec journal_retention_ms() :: pos_integer()
  def journal_retention_ms, do: JournalReclaim.retention_ms()

  @doc "The data paths of a scheduled contact; see `ContactRuntimeConfig.resolve_paths/1`."
  def resolve_contact_paths(%ScheduledContact{} = scheduled_contact),
    do: ContactRuntimeConfig.resolve_paths(scheduled_contact)

  @doc "`resolve_contact_paths/1` for many contacts in one read."
  def resolve_contact_paths_many(contacts), do: ContactRuntimeConfig.resolve_paths_many(contacts)

  @doc "The mission's contacts that are defined or active."
  @spec list_open_contacts(binary(), binary()) :: [RealizedContact.t()]
  def list_open_contacts(organization_id, mission_id),
    do: OpenContacts.list(organization_id, mission_id)

  @doc "Second connections the shared listener refused during a contact; nil when none recorded."
  @spec second_connections_refused(binary(), binary(), binary()) :: non_neg_integer() | nil
  def second_connections_refused(organization_id, mission_id, realized_contact_id),
    do:
      ListenerRefusals.second_connections_refused(
        organization_id,
        mission_id,
        realized_contact_id
      )

  @doc "The mission's shared-listener adapters and their refusal windows (live, ux U50)."
  @spec listener_refusals(binary()) :: [map()]
  def listener_refusals(mission_id), do: Runtime.listener_refusals(mission_id)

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

  @doc "A scheduled contact's recorded revisions, oldest first."
  @spec list_contact_revisions(binary(), binary()) :: [map()]
  def list_contact_revisions(organization_id, scheduled_contact_id),
    do: ScheduledContactRevisions.list(organization_id, scheduled_contact_id)

  @doc "A realized contact's frame-SCID mismatch entries; see `ScidMismatch.entries/1`."
  def scid_mismatch_entries(%RealizedContact{} = contact), do: ScidMismatch.entries(contact)

  @doc "Whether most of the contact's checked frames were refused; see `ScidMismatch.most?/1`."
  def scid_mismatch_most?(entries), do: ScidMismatch.most?(entries)

  @doc "Whether the contact's settlement raised the item; see `ScidMismatch.raised?/1`."
  def scid_mismatch_raised?(%RealizedContact{} = contact), do: ScidMismatch.raised?(contact)

  @doc "Where the item stands at `now`; see `ScidMismatch.lifecycle/2`."
  def scid_mismatch_lifecycle(%RealizedContact{} = contact, now),
    do: ScidMismatch.lifecycle(contact, now)

  @doc "Seconds after settle that an unseen item retires; see `ScidMismatch.retire_after_s/0`."
  def scid_mismatch_retire_after_s, do: ScidMismatch.retire_after_s()

  @doc "Providers' abandoned passes after an archive; see `ProviderArchiveReservations.abandoned_groups/3`."
  def abandoned_provider_groups(organization_id, mission_id, now),
    do: ProviderArchiveReservations.abandoned_groups(organization_id, mission_id, now)

  @doc "Providers with an abandonment whose window is still open."
  def abandoned_provider_count(organization_id, mission_id, now),
    do: ProviderArchiveReservations.abandoned_provider_count(organization_id, mission_id, now)

  @doc "Abandonments whose windows ended within the fade-out period."
  def expired_provider_abandonments(organization_id, mission_id, since, now),
    do: ProviderArchiveReservations.expired_abandonments(organization_id, mission_id, since, now)

  defp put_organization_scope(%ScheduledContact{} = scheduled_contact, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case scheduled_contact.organization_id do
      nil ->
        {:ok, %ScheduledContact{scheduled_contact | organization_id: organization_id}}

      ^organization_id ->
        {:ok, scheduled_contact}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          scheduled_contact.mission_id}}
    end
  end

  defp put_organization_scope(%RealizedContact{} = realized_contact, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case realized_contact.organization_id do
      nil ->
        {:ok, %RealizedContact{realized_contact | organization_id: organization_id}}

      ^organization_id ->
        {:ok, realized_contact}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          realized_contact.mission_id}}
    end
  end
end
