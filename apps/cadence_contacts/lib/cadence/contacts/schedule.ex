defmodule Cadence.Contacts.Schedule do
  @moduledoc """
  Control's boundary for the contact ledger: scheduled and realized contacts, their actions and
  revisions, the scheduler's wakeups and the data paths a contact resolves.

  Schedule is the lowest of the four contact features (Schedule < Bookings < Settlement < Execution):
  nothing here calls them. What control runs against, the exact runtime spec handed to data, is
  `Cadence.Contacts.Schedule.Runtime`.
  """

  alias Cadence.Contacts.Schedule.{
    ContactRuntimeConfig,
    ContactStore,
    HealthSample,
    OpenContacts,
    ScheduledContactRevisions,
    Scheduler,
    SchedulerReadModel
  }

  alias Cadence.Contacts.Schedule.Contracts.{ContactAction, RealizedContact, ScheduledContact}
  alias Cadence.Fleet.ProcessNamespace
  alias Cadence.Platform.Missions

  @doc """
  The registered name of a mission's contact scheduler, in the mission control registry of the
  process namespace (Fleet's, `Cadence.Fleet.ProcessNamespace`; the default one without it).
  """
  @spec scheduler_name(ProcessNamespace.t(), binary()) :: {:via, Registry, {atom(), term()}}
  def scheduler_name(%ProcessNamespace{} = process_namespace, mission_id),
    do: ProcessNamespace.via(process_namespace, {:contact_scheduler, mission_id})

  @spec scheduler_name(binary()) :: {:via, Registry, {atom(), term()}}
  def scheduler_name(mission_id) when is_binary(mission_id),
    do: scheduler_name(ProcessNamespace.default(), mission_id)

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

  @doc "`list_contact_actions/3` for several missions and from `since` on, in one read."
  @spec list_contact_actions_many(binary(), [binary()], DateTime.t() | nil) :: [ContactAction.t()]
  def list_contact_actions_many(organization_id, mission_ids, since),
    do: ContactStore.list_actions_many(organization_id, mission_ids, since)

  @doc "Realized contacts by `{mission_id, realized_contact_id}`, for ids in several missions, in one read."
  @spec fetch_realized_contacts_in(binary(), [binary()], [binary()]) :: %{
          {binary(), binary()} => RealizedContact.t()
        }
  def fetch_realized_contacts_in(organization_id, mission_ids, ids),
    do: ContactStore.fetch_realized_in(organization_id, mission_ids, ids)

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

  @doc "The data paths of a scheduled contact; see `ContactRuntimeConfig.resolve_paths/1`."
  def resolve_contact_paths(%ScheduledContact{} = scheduled_contact),
    do: ContactRuntimeConfig.resolve_paths(scheduled_contact)

  @doc "`resolve_contact_paths/1` for many contacts in one read."
  def resolve_contact_paths_many(contacts), do: ContactRuntimeConfig.resolve_paths_many(contacts)

  @doc "What the mission health sampler reads of a mission's contacts, bounded: `HealthSample`."
  @spec health_sample(binary(), DateTime.t()) :: HealthSample.t()
  def health_sample(mission_id, %DateTime{} = since), do: HealthSample.load(mission_id, since)

  @doc "The mission's contacts that are defined or active."
  @spec list_open_contacts(binary(), binary()) :: [RealizedContact.t()]
  def list_open_contacts(organization_id, mission_id),
    do: OpenContacts.list(organization_id, mission_id)

  @doc "A scheduled contact's recorded revisions, oldest first."
  @spec list_contact_revisions(binary(), binary()) :: [map()]
  def list_contact_revisions(organization_id, scheduled_contact_id),
    do: ScheduledContactRevisions.list(organization_id, scheduled_contact_id)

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
