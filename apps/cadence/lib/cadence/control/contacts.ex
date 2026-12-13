defmodule Cadence.Control.Contacts do
  @moduledoc """
  Control's boundary for contacts: scheduled and realized contacts and their lifecycle, the
  reconciler's wakeups, provider reservation resolution, and the approved-plan handoff.

  What control runs against, the exact runtime spec handed to data, is
  `Cadence.Control.Contacts.Runtime`.
  """

  alias Cadence.Control.ContactPlanning.{ContactPlanExecutionItem, ContactPlanExecutions}
  alias Cadence.Management.ContactPlanning, as: PlanRecords

  alias Cadence.Control.Contacts.{
    AttentionActions,
    BookingResolutions,
    ContactLifecycle,
    ContactRuntimeConfig,
    ContactStore,
    JournalReclaim,
    ListenerRefusals,
    OpenContacts,
    ProviderArchiveReservations,
    ProviderChangeApprovals,
    ProviderReservationChanges,
    ProviderReservations,
    Runtime,
    ScheduleCommands,
    ScheduledContactRevisions,
    Scheduler,
    SchedulerReadModel,
    ScidMismatch,
    SingleBookings,
    UplinkLegs
  }

  alias Cadence.Control.Contacts.Contracts.{
    ContactAction,
    ProviderReservation,
    RealizedContact,
    ScheduledContact
  }

  alias Cadence.Control.ContactPlanning.FleetRunLock
  alias Cadence.Management.ContactPlanning.Contracts.ApprovedContactPlan
  alias Cadence.Management.ContactPlanning.Contracts.ConfirmationWindow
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

  @doc "Waits for in-flight contact scheduling before mission shutdown or reconfiguration."
  @spec await_scheduler_settled(GenServer.server()) :: {:ok, term()} | {:error, :noproc}
  def await_scheduler_settled(server) do
    case GenServer.whereis(server) do
      pid when is_pid(pid) -> Scheduler.await_settled(server)
      nil -> {:ok, :disabled}
    end
  end

  @spec accept_approved_plan(ApprovedContactPlan.t()) :: :ok | {:error, term()}
  def accept_approved_plan(%ApprovedContactPlan{} = approved_plan),
    do: ContactPlanExecutions.accept(approved_plan)

  @spec approve_and_accept_plan(
          Scope.t(),
          binary(),
          binary(),
          pos_integer(),
          binary(),
          binary(),
          keyword()
        ) :: {:ok, ApprovedContactPlan.t()} | {:error, term()}
  def approve_and_accept_plan(
        %Scope{} = current_scope,
        mission_id,
        plan_id,
        expected_version,
        expected_hash,
        reason,
        opts \\ []
      ) do
    with {:ok, approved_plan} <-
           PlanRecords.approve_plan(
             current_scope,
             mission_id,
             plan_id,
             expected_version,
             expected_hash,
             reason,
             opts
           ),
         :ok <- accept_approved_plan(approved_plan) do
      {:ok, approved_plan}
    end
  end

  @spec execute_approved_plan(Scope.t(), binary(), binary(), keyword()) ::
          {:ok, %{plan: struct(), items: [ContactPlanExecutionItem.t()]}} | {:error, term()}
  def execute_approved_plan(%Scope{} = current_scope, mission_id, plan_id, opts \\ []) do
    with {:ok, approved_plan} <-
           PlanRecords.fetch_approved_plan(
             current_scope.organization_id,
             mission_id,
             plan_id
           ),
         :ok <- expected_approved_plan(approved_plan, opts),
         :ok <- accept_approved_plan(approved_plan) do
      ContactPlanExecutions.execute(current_scope, mission_id, plan_id, opts)
    end
  end

  defp expected_approved_plan(approved_plan, opts) do
    case {Keyword.fetch(opts, :expected_plan_version), Keyword.fetch(opts, :expected_plan_hash)} do
      {:error, :error} ->
        :ok

      {{:ok, version}, {:ok, hash}}
      when is_integer(version) and is_binary(hash) and
             version == approved_plan.contact_plan_version and
             hash == approved_plan.content_sha256 ->
        :ok

      _ ->
        {:error, :stale_contact_plan_evidence}
    end
  end

  @spec list_plan_execution(binary(), binary(), binary(), pos_integer()) ::
          [ContactPlanExecutionItem.t()]
  def list_plan_execution(organization_id, mission_id, plan_id, version),
    do: ContactPlanExecutions.list(organization_id, mission_id, plan_id, version)

  @doc """
  A plan's lifecycle as operators see it (DECISIONS #52). An `executing` plan that no session
  is executing reads by its unfinished items:

  - `:interrupted` when any were never placed (`pending`/`requesting`). Execute resumes those
    and only re-reads `uncertain` ones; it never re-sends them.
  - `:unconfirmed` when an `uncertain` item (placed, provider hasn't answered) has waited past
    the provider confirmation window, counted from placement (`started_at`, set when the item is
    claimed just before the provider call), so later provider errors don't restart it. It needs
    operator resolution, not Execute.
  - `:executing` when every unfinished item is `uncertain` within the window. Nothing to
    resume; the plan settles when the provider confirms.

  A `partially_reserved` plan reads the same way when no session is executing it (U61, 11-16):
  the execution projection writes `partially_reserved` as soon as one item is reserved, while the
  rest may still be pending. A run that stopped after booking some passes then reads
  `:interrupted`, not booked. With nothing unfinished it stays `:partially_reserved` (the
  failed items have their own resolution).

  Options: `:now`, `:confirmation_window_ms` (default from `:provider_confirmation_window_ms`).
  """
  @spec plan_state(binary(), binary(), binary(), atom(), keyword()) :: atom()
  def plan_state(organization_id, mission_id, plan_id, lifecycle_state, opts \\ [])

  def plan_state(organization_id, mission_id, plan_id, state, opts)
      when state in [:executing, :partially_reserved] do
    if FleetRunLock.key_held?(
         ContactPlanExecutions.execution_key(organization_id, mission_id, plan_id)
       ),
       do: state,
       else: unattended_state(organization_id, mission_id, plan_id, state, opts)
  end

  def plan_state(_organization_id, _mission_id, _plan_id, lifecycle_state, _opts),
    do: lifecycle_state

  defp unattended_state(organization_id, mission_id, plan_id, state, opts) do
    unfinished =
      organization_id
      |> plan_items(mission_id, plan_id)
      |> Enum.filter(&(&1.lifecycle_state in [:pending, :requesting, :uncertain]))

    cond do
      unfinished == [] and state == :partially_reserved -> :partially_reserved
      unfinished == [] -> :interrupted
      Enum.any?(unfinished, &(&1.lifecycle_state != :uncertain)) -> :interrupted
      Enum.any?(unfinished, &ConfirmationWindow.overdue?(&1, opts)) -> :unconfirmed
      true -> state
    end
  end

  defp plan_items(organization_id, mission_id, plan_id) do
    case PlanRecords.fetch_approved_plan(organization_id, mission_id, plan_id) do
      {:ok, approved} ->
        list_plan_execution(organization_id, mission_id, plan_id, approved.contact_plan_version)

      {:error, _reason} ->
        []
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

  @doc "Marks a missed pass as seen; see `AttentionActions.acknowledge_missed_start/3`."
  def acknowledge_missed_contact_start(scope, mission_id, id),
    do: AttentionActions.acknowledge_missed_start(scope, mission_id, id)

  @doc "Whether a contact that failed to start is missed; see `AttentionActions.start_window_state/3`."
  def contact_start_window_state(contact, reservation, now),
    do: AttentionActions.start_window_state(contact, reservation, now)

  @doc "Closes a lost settlement as seen; see `AttentionActions.acknowledge_lost_settlement/3`."
  def acknowledge_lost_settlement(scope, mission_id, id),
    do: AttentionActions.acknowledge_lost_settlement(scope, mission_id, id)

  @doc "Starts a stopped settlement replay again; see `AttentionActions.retry_settlement/3`."
  def retry_contact_settlement(scope, mission_id, id),
    do: AttentionActions.retry_settlement(scope, mission_id, id)

  @doc "Marks a SCID mismatch as seen; see `AttentionActions.acknowledge_scid_mismatch/3`."
  def acknowledge_scid_mismatch(scope, mission_id, id),
    do: AttentionActions.acknowledge_scid_mismatch(scope, mission_id, id)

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

  @doc "Resolves an unconfirmed booking by the operator's word; see `BookingResolutions.resolve/6`."
  def resolve_booking(scope, mission_id, item_id, action, attrs, opts \\ []),
    do: BookingResolutions.resolve(scope, mission_id, item_id, action, attrs, opts)

  @doc "Acknowledges an open booking conflict; see `BookingResolutions.acknowledge_conflict/3`."
  def acknowledge_booking_conflict(scope, mission_id, id),
    do: BookingResolutions.acknowledge_conflict(scope, mission_id, id)

  @doc "Resolves a booking conflict by hand; see `BookingResolutions.resolve_conflict/4`."
  def resolve_booking_conflict(scope, mission_id, id, action),
    do: BookingResolutions.resolve_conflict(scope, mission_id, id, action)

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
