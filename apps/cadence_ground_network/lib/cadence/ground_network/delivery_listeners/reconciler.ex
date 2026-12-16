defmodule Cadence.GroundNetwork.DeliveryListeners.Reconciler do
  @moduledoc """
  Keeps the authorization of a mission's running listener adapters current.

  One per mission, a child of `Cadence.Fleet.MissionControl.MissionRuntime`. It observes what data holds
  (`ProviderAdapters.listener_authorizations/2`), derives the desired authorization once per
  distinct binding (`DeliveryListeners.resolve/1`, two statements) and pushes it to every adapter
  of that binding (`ProviderAdapters.update_listener_authorization/7`). A push the adapter already
  holds only renews its lease.

  Triggers: a periodic tick (30 s against the 60 s lease), a listener adapter announcing it
  started (`Contracts.ListenerStarted`: a restarted adapter holds only what its spec carried, so
  the reconciler resolves and pushes for that adapter at once; announcements arriving together are
  coalesced into one observation), the credential fact for the binding it
  concerns (revocation reaches the adapter in one resolve and one call), and the mission's
  `:configuration_changed` and `:providers_changed` read updates. Every trigger is repaired by the
  next tick, and the process keeps no state worth persisting: a restart re-observes data and
  re-derives the desired value from management rows.

  Several nodes may each run a reconciler for the mission; pushes are idempotent and ordered by
  `issued_at`, and a revoked fingerprint stays revoked in data, so duplicates are harmless.

  Options: `:mission_id` (required), `:process_namespace`, `:runtime_process_namespace`,
  `:tick_ms`, `:data` (a module with `listener_authorizations/2` and
  `update_listener_authorization/7`, default `Cadence.MissionRuntime.ProviderAdapters`) and `:resolver` (a
  function from a `ListenerBinding` to a `ListenerAuthorization`).
  """

  use GenServer

  require Logger

  alias Cadence.Fleet.ProcessNamespace
  alias Cadence.GroundNetwork.DeliveryListeners
  alias Cadence.GroundNetwork.ProviderDeliveryCredentials.Contracts.Facts
  alias Cadence.MissionRuntime.ProcessNamespace, as: RuntimeProcessNamespace
  alias Cadence.MissionRuntime.ProviderAdapters

  alias Cadence.MissionRuntime.ProviderAdapters.Contracts.{
    ListenerStarted,
    UpdateListenerAuthorization
  }

  alias Cadence.Platform.ScopedReadUpdates

  @default_tick_ms 30_000
  @read_events [:configuration_changed, :providers_changed]

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts) when is_list(opts) do
    mission_id = Keyword.fetch!(opts, :mission_id)
    GenServer.start_link(__MODULE__, opts, name: name(process_namespace(opts), mission_id))
  end

  defp process_namespace(opts),
    do: Keyword.get_lazy(opts, :process_namespace, &ProcessNamespace.default/0)

  @doc "The reconciler's process name."
  @spec name(ProcessNamespace.t(), binary()) :: {:via, Registry, {atom(), term()}}
  def name(%ProcessNamespace{} = process_namespace, mission_id),
    do: ProcessNamespace.via(process_namespace, {:delivery_listener_reconciler, mission_id})

  @doc """
  Tells the mission's reconciler to follow an organization's configuration changes. A cast: no
  reconciler running (a mission without one) is not an error.
  """
  @spec watch(binary(), binary()) :: :ok
  def watch(organization_id, mission_id),
    do: watch(ProcessNamespace.default(), organization_id, mission_id)

  @spec watch(ProcessNamespace.t(), binary(), binary()) :: :ok
  def watch(%ProcessNamespace{} = process_namespace, organization_id, mission_id),
    do: GenServer.cast(name(process_namespace, mission_id), {:watch, organization_id})

  @doc "Reconciles every running listener of the mission now and returns when it has settled."
  @spec reconcile(ProcessNamespace.t(), binary()) :: :ok | {:error, :noproc}
  def reconcile(%ProcessNamespace{} = process_namespace, mission_id) do
    GenServer.call(name(process_namespace, mission_id), :reconcile, :infinity)
  catch
    :exit, {:noproc, _details} -> {:error, :noproc}
  end

  @impl true
  def init(opts) do
    mission_id = Keyword.fetch!(opts, :mission_id)
    :ok = Facts.subscribe(self())
    :ok = ListenerStarted.subscribe(mission_id, self())

    state = %{
      mission_id: mission_id,
      started: MapSet.new(),
      runtime_process_namespace:
        Keyword.get_lazy(opts, :runtime_process_namespace, &RuntimeProcessNamespace.default/0),
      tick_ms: Keyword.get(opts, :tick_ms, @default_tick_ms),
      data: Keyword.get(opts, :data, ProviderAdapters),
      resolver: Keyword.get(opts, :resolver, &DeliveryListeners.resolve/1),
      organizations: MapSet.new()
    }

    {:ok, schedule_tick(state)}
  end

  @impl true
  def handle_call(:reconcile, _from, state) do
    {:reply, :ok, reconcile_state(state, :all, nil)}
  end

  # The EventBus delivers a fact by call (synchronous delivery) or cast. A call is answered at once
  # so the publisher never waits for the reconcile.
  def handle_call({:cadence_fact, _topic, fact}, _from, state),
    do: {:reply, :ok, state, {:continue, {:fact, fact}}}

  @impl true
  def handle_cast({:watch, organization_id}, state) do
    {:noreply, subscribe(state, organization_id)}
  end

  def handle_cast({:cadence_fact, _topic, fact}, state),
    do: {:noreply, state, {:continue, {:fact, fact}}}

  @impl true
  def handle_continue(
        {:fact, {:delivery_credentials_changed, %{mission_id: mission_id} = fact}},
        %{mission_id: mission_id} = state
      ) do
    causation = "#{fact.credential_ref}:#{fact.change}:#{DateTime.to_iso8601(fact.occurred_at)}"
    {:noreply, reconcile_state(state, {:binding, fact.delivery_binding_id}, causation)}
  end

  def handle_continue(
        {:fact, %ListenerStarted{mission_id: mission_id, status: status}},
        %{mission_id: mission_id} = state
      ) do
    key = {status.realized_contact_id, status.path_id, status.provider_binding_id}

    if MapSet.size(state.started) == 0, do: send(self(), :reconcile_started)
    {:noreply, %{state | started: MapSet.put(state.started, key)}}
  end

  def handle_continue({:fact, _other_mission_or_fact}, state), do: {:noreply, state}

  @impl true
  def handle_info(:tick, state) do
    {:noreply, state |> reconcile_state(:all, nil) |> schedule_tick()}
  end

  def handle_info(:reconcile_started, state) do
    started = state.started
    {:noreply, reconcile_state(%{state | started: MapSet.new()}, {:started, started}, "started")}
  end

  def handle_info({event, _org, mission_id}, %{mission_id: mission_id} = state)
      when event in @read_events,
      do: {:noreply, reconcile_state(state, :all, nil)}

  def handle_info(_message, state), do: {:noreply, state}

  defp schedule_tick(state) do
    Process.send_after(self(), :tick, state.tick_ms)
    state
  end

  defp subscribe(state, organization_id) do
    if MapSet.member?(state.organizations, organization_id) do
      state
    else
      Enum.each(@read_events, &ScopedReadUpdates.subscribe(&1, organization_id, state.mission_id))
      %{state | organizations: MapSet.put(state.organizations, organization_id)}
    end
  end

  defp reconcile_state(state, scope, causation) do
    statuses =
      state.data.listener_authorizations(state.runtime_process_namespace, state.mission_id)

    state = Enum.reduce(statuses, state, &subscribe(&2, &1.binding.organization_id))

    statuses
    |> Enum.filter(&in_scope?(&1, scope))
    |> Enum.group_by(& &1.binding)
    |> Enum.each(fn {binding, group} -> push_binding(state, binding, group, causation) end)

    state
  end

  defp in_scope?(_status, :all), do: true

  defp in_scope?(status, {:started, keys}),
    do:
      MapSet.member?(
        keys,
        {status.realized_contact_id, status.path_id, status.provider_binding_id}
      )

  defp in_scope?(status, {:binding, delivery_binding_id}),
    do: status.binding.delivery_binding_id == delivery_binding_id

  # A binding that cannot be resolved is left alone: its adapters' leases lapse and they refuse,
  # which is the fail-closed answer for "management could not be read".
  defp push_binding(state, binding, statuses, causation) do
    authorization = state.resolver.(binding)
    Enum.each(statuses, &push(state, &1, authorization, causation))
  rescue
    exception ->
      Logger.error(
        "Delivery listener authorization for #{binding.delivery_binding_id} not resolved: " <>
          Exception.format(:error, exception, __STACKTRACE__)
      )
  end

  defp push(state, status, authorization, causation) do
    request = %UpdateListenerAuthorization{
      request_id: UpdateListenerAuthorization.request_id(authorization),
      causation_id: causation,
      organization_id: authorization.organization_id,
      mission_id: authorization.mission_id,
      realized_contact_id: status.realized_contact_id,
      path_id: status.path_id,
      provider_binding_id: status.provider_binding_id,
      authorization: authorization
    }

    state.data.update_listener_authorization(
      state.runtime_process_namespace,
      state.mission_id,
      status.realized_contact_id,
      status.path_id,
      status.provider_binding_id,
      status.adapter_key,
      request
    )
    |> record(status)
  end

  defp record({:ok, applied}, status) do
    :telemetry.execute(
      [:cadence, :delivery_listeners, :push],
      %{count: 1},
      %{effect: applied.effect, delivery_binding_id: status.binding.delivery_binding_id}
    )

    if applied.effect == :rejected_mismatch do
      Logger.warning(
        "Listener #{status.provider_binding_id} refused the authorization for " <>
          "#{status.binding.delivery_binding_id}: it holds another binding"
      )
    end
  end

  defp record({:error, reason}, status) do
    :telemetry.execute(
      [:cadence, :delivery_listeners, :push],
      %{count: 1},
      %{effect: reason, delivery_binding_id: status.binding.delivery_binding_id}
    )
  end
end
