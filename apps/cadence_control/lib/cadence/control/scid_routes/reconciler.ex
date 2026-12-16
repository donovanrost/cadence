defmodule Cadence.Control.ScidRoutes.Reconciler do
  @moduledoc """
  Pushes a mission's SCID routes to the data plane (`Missions.update_scid_routes/2`): the
  `ScidRoutesBasis` of every source endpoint the active runtime generation names, built by
  `Cadence.Control.ScidRoutes`. A craft's SCID is edited through the spacecraft API with no
  activation, and a relay's set through a reviewed change, so the routes are pushed again:

    * **before a generation is applied** (`push/3`, called by `MissionRuntimeReconciler`): the
      first partition of that generation starts with the routes of its endpoint, never without;
    * **on a clock** (`tick_ms`, 60 s), which also covers a relay's set and a lost basis;
    * **when a craft's configuration changes** (`:spacecraft_configuration_changed`, coalesced);
    * **promptly after a refusal** (`ScidRefused`: a stale SCID shows as one): only the refused
      endpoints are read again.

  One basis per mission and three reads per push, never a request per craft. The data plane keeps
  the newest and ignores an unchanged one, so pushing is cheap and idempotent. A push that cannot be
  built leaves the data plane with the basis it holds: a doubt refuses no frame.
  """

  use GenServer

  require Logger

  alias Cadence.Control.FleetSupervisor.ProcessNamespace
  alias Cadence.Control.Missions.MissionRuntime
  alias Cadence.Control.ScidRoutes, as: Builder
  alias Cadence.MissionRuntime.Engine.Contracts.Facts
  alias Cadence.MissionRuntime.Engine.Contracts.MissionRuntimeSpec
  alias Cadence.MissionRuntime.Engine.Contracts.SourceRuntimeBases
  alias Cadence.MissionRuntime.MissionGenerations
  alias Cadence.MissionRuntime.ProcessNamespace, as: RuntimeProcessNamespace
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRefused
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutesBasis
  alias Cadence.MissionRuntime.Protocol.Contracts.UpdateScidRoutes
  alias Cadence.Platform.ScopedReadUpdates

  @default_tick_ms 60_000
  @default_debounce_ms 1_000

  def start_link(opts) when is_list(opts) do
    mission_id = Keyword.fetch!(opts, :mission_id)

    GenServer.start_link(__MODULE__, opts,
      name: MissionRuntime.scid_routes_reconciler_name(process_namespace(opts), mission_id)
    )
  end

  @doc """
  Builds and pushes the routes of the source endpoints `spec` names, and returns once the data plane
  has them: control applies the generation after this, so its first partition starts with routes.
  `:ok` also when the mission has no reconciler (nothing is checked then).
  """
  @spec push(ProcessNamespace.t(), binary(), MissionRuntimeSpec.t()) :: :ok | {:error, term()}
  def push(%ProcessNamespace{} = process_namespace, mission_id, %MissionRuntimeSpec{} = spec) do
    GenServer.call(
      MissionRuntime.scid_routes_reconciler_name(process_namespace, mission_id),
      {:push, spec},
      :infinity
    )
  catch
    :exit, {reason, _details} when reason in [:noproc, :normal, :shutdown] -> :ok
  end

  @doc "What the reconciler last pushed, for status and tests."
  @spec snapshot(ProcessNamespace.t(), binary()) :: map()
  def snapshot(%ProcessNamespace{} = process_namespace, mission_id) do
    GenServer.call(
      MissionRuntime.scid_routes_reconciler_name(process_namespace, mission_id),
      :snapshot
    )
  end

  @impl true
  def init(opts) do
    mission_id = Keyword.fetch!(opts, :mission_id)
    runtime_namespace = runtime_process_namespace(opts)
    :ok = Facts.subscribe_scid_refused(mission_id)

    state = %{
      mission_id: mission_id,
      runtime_process_namespace: runtime_namespace,
      organization_id: nil,
      sources: [],
      active: nil,
      routes: %{},
      refused: MapSet.new(),
      pushes: 0,
      last_verdict: nil,
      tick_ms: Keyword.get(opts, :tick_ms, @default_tick_ms),
      debounce_ms: Keyword.get(opts, :debounce_ms, @default_debounce_ms),
      build: Keyword.get(opts, :build, &Builder.build_many/4),
      update: Keyword.get(opts, :update, &MissionGenerations.update_scid_routes/2),
      applied_spec: Keyword.get(opts, :applied_spec, &MissionGenerations.applied_spec/2),
      debounce_timer: nil
    }

    {:ok, schedule_tick(state)}
  end

  @impl true
  def handle_call({:push, %MissionRuntimeSpec{} = spec}, _from, state) do
    {reply, state} = push_spec(state, spec)
    {:reply, reply, state}
  end

  # A refusal observation (`Facts.subscribe_scid_refused/1`): the bus delivers by call or cast.
  def handle_call({:cadence_fact, _topic, %ScidRefused{} = refused}, _from, state),
    do: {:reply, :ok, refusal(state, refused)}

  def handle_call(:snapshot, _from, state) do
    {:reply,
     %{
       sources: length(state.sources),
       pushes: state.pushes,
       last_verdict: state.last_verdict,
       routes: state.routes
     }, state}
  end

  @impl true
  def handle_cast({:cadence_fact, _topic, %ScidRefused{} = refused}, state),
    do: {:noreply, refusal(state, refused)}

  @impl true
  def handle_info(:tick, state) do
    {_reply, state} = refresh_all(state)
    {:noreply, schedule_tick(state)}
  end

  # A craft's SCID was edited, or a refusal was observed: coalesced, because a rollout edits many.
  def handle_info({:spacecraft_configuration_changed, _org, _mission}, state),
    do: {:noreply, debounce(%{state | refused: :all})}

  def handle_info(%ScidRefused{} = refused, state), do: {:noreply, refusal(state, refused)}

  def handle_info(:debounced, %{refused: :all} = state) do
    {_reply, state} = refresh_all(%{state | debounce_timer: nil, refused: MapSet.new()})
    {:noreply, state}
  end

  def handle_info(:debounced, state) do
    {_reply, state} =
      refresh_endpoints(%{state | debounce_timer: nil, refused: MapSet.new()}, state.refused)

    {:noreply, state}
  end

  def handle_info(_ignored, state), do: {:noreply, state}

  defp refusal(state, %ScidRefused{source_endpoint_id: endpoint}),
    do: debounce(%{state | refused: add_refused(state.refused, endpoint)})

  defp add_refused(:all, _endpoint), do: :all
  defp add_refused(refused, endpoint), do: MapSet.put(refused, endpoint)

  defp debounce(%{debounce_timer: nil} = state),
    do: %{state | debounce_timer: Process.send_after(self(), :debounced, state.debounce_ms)}

  defp debounce(state), do: state

  defp schedule_tick(state) do
    Process.send_after(self(), :tick, state.tick_ms)
    state
  end

  defp push_spec(state, %MissionRuntimeSpec{} = spec) do
    sources =
      case spec.source_runtime_bases do
        %SourceRuntimeBases{} = bases -> SourceRuntimeBases.endpoints(bases)
        nil -> []
      end

    state =
      subscribe_to_changes(%{
        state
        | organization_id: spec.organization_id,
          sources: sources,
          active: MapSet.new(sources),
          routes: %{}
      })

    build_and_push(state, sources, %{})
  end

  # The generation the data plane applied last, for a tick of a reconciler that was never told one
  # (control restarted: the data plane kept its basis, but this process kept nothing).
  defp refresh_all(%{organization_id: nil} = state) do
    case state.applied_spec.(state.runtime_process_namespace, state.mission_id) do
      {:ok, %MissionRuntimeSpec{} = spec} -> push_spec(state, spec)
      _not_running -> {:ok, state}
    end
  end

  defp refresh_all(state), do: build_and_push(state, state.sources, %{})

  defp refresh_endpoints(%{organization_id: nil} = state, _endpoints), do: {:ok, state}

  defp refresh_endpoints(state, endpoints) do
    named = Enum.filter(state.sources, &MapSet.member?(endpoints, &1))
    if named == [], do: {:ok, state}, else: build_and_push(state, named, state.routes)
  end

  # Builds the routes of `endpoints` and pushes them over `kept` (the routes of the others).
  defp build_and_push(state, endpoints, kept) do
    built = state.build.(state.organization_id, state.mission_id, endpoints, state.active)
    routes = Map.merge(kept, built)

    with {:ok, basis} <-
           ScidRoutesBasis.new(
             state.organization_id,
             state.mission_id,
             DateTime.utc_now(),
             routes
           ),
         {:ok, verdict} <-
           state.update.(state.runtime_process_namespace, %UpdateScidRoutes{
             request_id: Ecto.UUID.generate(),
             organization_id: state.organization_id,
             mission_id: state.mission_id,
             basis: basis
           }) do
      {:ok, %{state | routes: routes, pushes: state.pushes + 1, last_verdict: verdict}}
    else
      {:error, reason} = error ->
        Logger.warning("SCID routes push failed for #{state.mission_id}: #{inspect(reason)}")
        {error, %{state | last_verdict: {:error, reason}}}
    end
  rescue
    exception ->
      Logger.warning(
        "SCID routes could not be built for #{state.mission_id}: " <>
          Exception.format(:error, exception, __STACKTRACE__)
      )

      {{:error, :build_failed}, %{state | last_verdict: {:error, :build_failed}}}
  end

  defp subscribe_to_changes(%{organization_id: org} = state) when is_binary(org) do
    :ok = ScopedReadUpdates.subscribe(:spacecraft_configuration_changed, org, state.mission_id)
    state
  end

  defp subscribe_to_changes(state), do: state

  defp process_namespace(opts),
    do: Keyword.get_lazy(opts, :process_namespace, &ProcessNamespace.default/0)

  defp runtime_process_namespace(opts),
    do: Keyword.get_lazy(opts, :runtime_process_namespace, &RuntimeProcessNamespace.default/0)
end
