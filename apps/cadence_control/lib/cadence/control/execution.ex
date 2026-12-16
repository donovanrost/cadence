defmodule Cadence.Control.Execution do
  @moduledoc """
  Control's boundary for realized contacts: realizing, starting, ending and stopping them, the
  reconcile that drives them, the command window of a booked pass and the provider archive. It is the
  top of the four contact features and the registered `Cadence.Control.Schedule.Contracts.Reconciler`.
  """

  @behaviour Cadence.Control.Schedule.Contracts.Reconciler

  alias Cadence.Control.Schedule
  alias Cadence.Control.Execution.{CommandWindow, ContactLifecycle, ProviderArchiveReservations}
  alias Cadence.Control.Schedule.Contracts.RealizedContact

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
  The realized contact `realized_contact_id` if a command may release over it at `at`: it exists, its
  lifecycle is open (`defined` or `active`) and `command_window/4` is open. Same errors, same order
  as the by-id path of command dispatch always had.
  """
  @spec fetch_releasable_contact(binary(), binary(), binary(), DateTime.t()) ::
          {:ok, RealizedContact.t()} | {:error, term()}
  def fetch_releasable_contact(organization_id, mission_id, realized_contact_id, %DateTime{} = at) do
    with {:ok, %RealizedContact{} = contact} <-
           Schedule.fetch_realized_contact(organization_id, mission_id, realized_contact_id),
         :ok <- CommandWindow.ensure_releasable(contact),
         :ok <- CommandWindow.check(organization_id, mission_id, contact, at) do
      {:ok, contact}
    end
  end

  @doc """
  The mission's realized contacts a command may release over at `at`: `defined` or `active`, booked,
  with an open `command_window/4`. One batch of reads, the same set as asking about each contact.
  """
  @spec release_candidates(binary(), binary(), DateTime.t()) :: [RealizedContact.t()]
  def release_candidates(organization_id, mission_id, %DateTime{} = at),
    do: CommandWindow.candidates(organization_id, mission_id, at)

  @spec reconcile(DateTime.t()) :: {:ok, map()}
  @impl true
  def reconcile(%DateTime{} = reference_time) do
    ContactLifecycle.reconcile(reference_time)
  end

  @spec reconcile(binary(), DateTime.t()) :: {:ok, map()}
  @impl true
  def reconcile(mission_id, %DateTime{} = reference_time) when is_binary(mission_id) do
    ContactLifecycle.reconcile(mission_id, reference_time)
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

  @doc "Providers' abandoned passes after an archive; see `ProviderArchiveReservations.abandoned_groups/3`."
  def abandoned_provider_groups(organization_id, mission_id, now),
    do: ProviderArchiveReservations.abandoned_groups(organization_id, mission_id, now)

  @doc "Providers with an abandonment whose window is still open."
  def abandoned_provider_count(organization_id, mission_id, now),
    do: ProviderArchiveReservations.abandoned_provider_count(organization_id, mission_id, now)

  @doc "Abandonments whose windows ended within the fade-out period."
  def expired_provider_abandonments(organization_id, mission_id, since, now),
    do: ProviderArchiveReservations.expired_abandonments(organization_id, mission_id, since, now)
end
