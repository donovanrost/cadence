defmodule Cadence.Workspace.Dashboards.RuntimeFactConsumer do
  @moduledoc """
  Dashboard-owned consumer for committed domain facts that affect runtime data, among them the
  version-changed fact Management publishes when a dashboard's current version moves.

  Producers publish facts through their own public boundary. This consumer is
  solely responsible for translating those facts into dashboard cache and
  console invalidation semantics.

  The telemetry write fact is the exception to "translate and invalidate at once": a busy source
  publishes one per write, so it is folded into a `RuntimeInvalidation.Coalescer` and applied once
  per window (`config :cadence_workspace, :runtime_invalidation_window_ms`, 250 by default). A
  flush that fails keeps its batch and is retried at the next window; the first failure of a
  streak is logged.

  No invalidation is ever dropped (QA-4802): a fact of any other kind whose invalidation fails (the
  cache did not answer) is kept and applied again every window until it succeeds, so a stale entry
  cannot outlive its change. Applying one twice is harmless. The first failure of a streak is
  logged. Entries that no invalidation reaches still expire (`RuntimeCache`, entry TTL).

  The retry set is bounded (QA-4805, DEC-R64-1): at most 64 exact facts, each tried at most 10
  times. Past either, a fact is replaced by its widened form: the same kind of fact naming only
  its organization and mission, which invalidates everything of that kind in the mission and is
  announced on the same boundary. Widened facts are kept until they apply, so the set holds at
  most one per fact kind and mission, and no stale entry is forgotten.
  """

  use GenServer

  require Logger

  alias Cadence.Contacts.Schedule.Contracts.{RealizedContact, ScheduledContact}
  alias Cadence.Models.Catalog.Contracts.Facts
  alias Cadence.Models.Catalog.Contracts.Revision
  alias Cadence.Workspace.DashboardDefinitions.Contracts.Facts, as: DashboardFacts

  alias Cadence.DataConnections.DataSources.Contracts.DataSourceEvent
  alias Cadence.DataConnections.SourceHealth.Contracts.SourceHealthEvent
  alias Cadence.DataConnections.SourceWatermarks.Contracts.SourceWatermarkEvent
  alias Cadence.Flight.DataSources.DataBindingEvent

  alias Cadence.Platform.EventBus
  alias Cadence.Telemetry.Limits.Contracts.DefinitionLifecycleEvent
  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeComposition, RuntimeInvalidation}
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation.Coalescer

  alias Cadence.Telemetry.Storage.Contracts.{
    ObservationIdentitySelectionChanged,
    ObservationIdentityStateChanged,
    ObservationsCommitted
  }

  @flush_event [:cadence, :workspace, :runtime_invalidation, :flush]
  @max_retry_facts 64
  @max_retry_attempts 10

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts \\ []) do
    GenServer.start_link(__MODULE__, opts, name: Keyword.get(opts, :name, __MODULE__))
  end

  @impl true
  def init(opts) do
    opts = with_configured_defaults(opts)
    event_bus = Keyword.get(opts, :event_bus, EventBus)

    :ok = Facts.subscribe(event_bus, self())
    :ok = Cadence.Contacts.Schedule.Contracts.Facts.subscribe(event_bus, self())
    :ok = Cadence.DataConnections.DataSources.Contracts.Facts.subscribe(event_bus, self())
    :ok = Cadence.DataConnections.SourceState.Contracts.Facts.subscribe(event_bus, self())
    :ok = Cadence.Telemetry.Limits.Contracts.Facts.subscribe(event_bus, self())
    :ok = Cadence.Telemetry.Storage.Contracts.Facts.subscribe(event_bus, self())
    :ok = DashboardFacts.subscribe(event_bus, self())

    {:ok,
     %{
       enabled?: Keyword.fetch!(opts, :enabled?),
       runtime_cache: Keyword.get(opts, :runtime_cache),
       window_ms: window_ms(opts),
       max_retry_facts: Keyword.get(opts, :max_retry_facts, @max_retry_facts),
       max_retry_attempts: Keyword.get(opts, :max_retry_attempts, @max_retry_attempts),
       coalescer: Coalescer.new(),
       failing: MapSet.new(),
       retry: %{facts: %{}, widened: MapSet.new()}
     }}
  end

  @impl true
  def handle_call({:cadence_fact, _topic, fact}, _from, state) do
    {:reply, :ok, maybe_consume(fact, state)}
  end

  @impl true
  def handle_cast({:cadence_fact, _topic, fact}, state) do
    {:noreply, maybe_consume(fact, state)}
  end

  @impl true
  def handle_info({:flush, key}, state), do: {:noreply, flush(key, state)}
  def handle_info(:retry, state), do: {:noreply, retry(state)}
  def handle_info(_message, state), do: {:noreply, state}

  defp maybe_consume(fact, state) do
    if enabled?(state), do: consume(fact, state), else: state
  end

  # Telemetry writes wait for the window; every other fact is applied now.
  defp consume(%ObservationsCommitted{} = fact, state) do
    case Coalescer.add(state.coalescer, fact) do
      {coalescer, :new_key} ->
        Process.send_after(self(), {:flush, Coalescer.key(fact)}, state.window_ms)
        %{state | coalescer: coalescer}

      {coalescer, :pending} ->
        %{state | coalescer: coalescer}
    end
  end

  defp consume(fact, state) do
    case apply_fact(fact, state) do
      {:error, reason} -> keep_for_retry(state, fact, reason)
      _applied -> state
    end
  end

  # The facts whose invalidation failed, applied again each window until they succeed. The set is
  # bounded (QA-4805): past `@max_retry_facts` distinct facts, or a fact that failed
  # `@max_retry_attempts` times, a fact is replaced by one wider invalidation of its mission
  # (`RuntimeInvalidation.scope_changed/2`), kept and retried until it applies. It is never
  # dropped, because the cache can still serve the stale entry while its owner is down.
  defp keep_for_retry(state, fact, reason) do
    if retry_empty?(state.retry) do
      Process.send_after(self(), :retry, state.window_ms)

      Logger.error(
        "Dashboard runtime invalidation failed, retrying every #{state.window_ms} ms: " <>
          inspect(reason, limit: 10)
      )
    end

    %{state | retry: add_retry(state.retry, fact, state.max_retry_facts)}
  end

  defp add_retry(%{facts: facts, widened: widened} = retry, fact, max_facts) do
    wide = widen(fact)

    cond do
      MapSet.member?(widened, wide) ->
        retry

      map_size(facts) >= max_facts and not Map.has_key?(facts, fact) ->
        escalate(retry, Enum.map(Map.keys(facts), &widen/1) ++ [wide])

      true ->
        %{retry | facts: Map.put_new(facts, fact, 0)}
    end
  end

  # Exact facts the widened ones cover are dropped; the widened ones are never dropped.
  defp escalate(%{facts: facts, widened: widened}, new_wide) do
    widened = Enum.reduce(new_wide, widened, &MapSet.put(&2, &1))
    facts = Map.reject(facts, fn {fact, _attempts} -> MapSet.member?(widened, widen(fact)) end)
    %{facts: facts, widened: widened}
  end

  defp retry_empty?(%{facts: facts, widened: widened}),
    do: map_size(facts) == 0 and MapSet.size(widened) == 0

  defp retry(%{retry: %{facts: facts, widened: widened}} = state) do
    widened = widened |> Enum.filter(&failed?(&1, state)) |> MapSet.new()

    {facts, exhausted} =
      Enum.reduce(facts, {%{}, []}, fn {fact, attempts}, {kept, exhausted} ->
        cond do
          not failed?(fact, state) -> {kept, exhausted}
          attempts + 1 >= state.max_retry_attempts -> {kept, [widen(fact) | exhausted]}
          true -> {Map.put(kept, fact, attempts + 1), exhausted}
        end
      end)

    retry = escalate(%{facts: facts, widened: widened}, exhausted)
    if not retry_empty?(retry), do: Process.send_after(self(), :retry, state.window_ms)
    %{state | retry: retry}
  end

  defp failed?(fact, state), do: match?({:error, _reason}, apply_fact(fact, state))

  # The same kind of fact naming only its organization and mission: the widest invalidation
  # of that kind that still announces on the mission topic.
  defp widen({:dashboard_version_changed, filters}),
    do: {:dashboard_version_changed, Map.take(filters, [:organization_id, :mission_id])}

  defp widen(%module{} = fact),
    do: struct(module, Map.take(fact, [:organization_id, :mission_id]))

  defp flush(key, state) do
    with {:ok, batch} <- Coalescer.fetch(state.coalescer, key),
         started = System.monotonic_time(),
         :ok <- RuntimeInvalidation.telemetry_written(batch, invalidation_opts(state)) do
      :telemetry.execute(
        @flush_event,
        %{
          facts: batch.facts,
          observables: length(batch.observable_ids),
          spacecraft_ids: spacecraft_count(batch.spacecraft_ids),
          cache_calls: 2 * (1 + length(batch.time_ranges)),
          duration: System.monotonic_time() - started
        },
        %{runtime_cache: runtime_cache_server(state)}
      )

      %{
        state
        | coalescer: Coalescer.drop(state.coalescer, key),
          failing: MapSet.delete(state.failing, key)
      }
    else
      :error ->
        state

      {:error, reason} ->
        # The batch stays; the next window applies it again together with what arrived since.
        Process.send_after(self(), {:flush, key}, state.window_ms)

        if not MapSet.member?(state.failing, key) do
          Logger.error(
            "Dashboard runtime invalidation of a telemetry write failed, retrying every " <>
              "#{state.window_ms} ms: #{inspect(reason, limit: 10)}"
          )
        end

        %{state | failing: MapSet.put(state.failing, key)}
    end
  end

  defp spacecraft_count(:all), do: -1
  defp spacecraft_count(ids), do: length(ids)

  defp runtime_cache_server(%{runtime_cache: nil}), do: nil

  defp runtime_cache_server(%{runtime_cache: runtime_cache}),
    do: RuntimeCache.server(RuntimeCache.client(runtime_cache))

  defp window_ms(opts) do
    Keyword.get_lazy(opts, :window_ms, fn ->
      Application.get_env(:cadence_workspace, :runtime_invalidation_window_ms, 250)
    end)
  end

  defp apply_fact({:dashboard_version_changed, filters}, state) when is_map(filters) do
    RuntimeInvalidation.dashboard_version_changed(filters, invalidation_opts(state))
  end

  defp apply_fact(%Revision{} = revision, state) do
    RuntimeInvalidation.catalog_revision_changed(
      %{organization_id: revision.organization_id, mission_id: revision.mission_id},
      invalidation_opts(state)
    )
  end

  defp apply_fact(%DefinitionLifecycleEvent{} = event, state) do
    RuntimeInvalidation.limit_definition_changed(
      %{
        organization_id: event.organization_id,
        mission_id: event.mission_id,
        observable: event.point_id,
        limit_set_name: event.limit_set_name,
        scope_type: event.scope_type,
        scope_ref: event.scope_ref,
        realm: event.realm,
        limit_definition_lifecycle_event_id: event.limit_definition_lifecycle_event_id,
        limit_definition_id: event.limit_definition_id,
        limit_definition_version: event.limit_definition_version,
        evidence_ref: %{
          kind: "limit_definition_lifecycle_event",
          id: event.limit_definition_lifecycle_event_id
        }
      },
      invalidation_opts(state)
    )
  end

  defp apply_fact(%DataSourceEvent{} = event, state) do
    RuntimeInvalidation.data_source_binding_changed(
      %{
        organization_id: event.organization_id,
        mission_id: event.mission_id,
        logical_source: logical_source(event.current_adapter),
        data_source_id: event.data_source_id,
        reason: event.event_type,
        evidence_ref: %{
          kind: "data_source_definition_event",
          id: event.data_source_event_id
        }
      },
      invalidation_opts(state)
    )
  end

  defp apply_fact(%DataBindingEvent{} = event, state) do
    RuntimeInvalidation.data_source_binding_changed(
      %{
        organization_id: event.organization_id,
        mission_id: event.mission_id,
        logical_source: event.current_logical_source,
        source_binding_id: event.binding_id,
        data_source_id: event.current_data_source_id,
        realm: event.current_realm,
        dataset: event.current_dataset,
        reason: event.event_type,
        evidence_ref: %{
          kind: "data_source_binding_event",
          id: event.data_binding_event_id
        }
      },
      invalidation_opts(state)
    )
  end

  defp apply_fact(%SourceHealthEvent{} = event, state) do
    RuntimeInvalidation.source_health_changed(
      %{
        organization_id: event.organization_id,
        mission_id: event.mission_id,
        logical_source: event.logical_source,
        data_source_id: event.data_source_id,
        source_binding_id: event.source_binding_id,
        realm: event.realm,
        replay_run_id: event.replay_run_id,
        dataset: event.dataset,
        source_health: event.source_health,
        previous_source_health: event.previous_source_health,
        reason: event.reason,
        observed_at: event.observed_at,
        evidence_ref: %{kind: "data_source_health_event", id: event.source_health_event_id}
      },
      invalidation_opts(state)
    )
  end

  defp apply_fact(%SourceWatermarkEvent{} = event, state) do
    RuntimeInvalidation.source_watermark_changed(
      %{
        organization_id: event.organization_id,
        mission_id: event.mission_id,
        logical_source: event.logical_source,
        data_source_id: event.data_source_id,
        source_binding_id: event.source_binding_id,
        realm: event.realm,
        replay_run_id: event.replay_run_id,
        dataset: event.dataset,
        complete_through: event.complete_through,
        previous_complete_through: event.previous_complete_through,
        latest_receipt_time: event.latest_receipt_time,
        previous_latest_receipt_time: event.previous_latest_receipt_time,
        evidence_ref: %{
          kind: "data_source_watermark_event",
          id: event.source_watermark_event_id
        }
      },
      invalidation_opts(state)
    )
  end

  defp apply_fact(%ObservationIdentitySelectionChanged{} = fact, state) do
    invalidate_revision_state(fact, state)
  end

  defp apply_fact(%ObservationIdentityStateChanged{} = fact, state) do
    invalidate_revision_state(fact, state)
  end

  defp apply_fact(%ScheduledContact{} = contact, state), do: invalidate_events(contact, state)
  defp apply_fact(%RealizedContact{} = contact, state), do: invalidate_events(contact, state)
  defp apply_fact(_fact, _state), do: :ok

  defp invalidate_revision_state(fact, state) do
    filters = %{
      organization_id: fact.organization_id,
      mission_id: fact.mission_id,
      logical_source: :telemetry,
      data_source_id: fact.data_source_id,
      source_binding_id: fact.binding_id,
      realm: fact.realm,
      replay_run_id: fact.replay_run_id,
      observable: fact.point_id,
      observation_identity_id: fact.observation_identity_id
    }

    filters =
      case Map.get(fact, :dependency) do
        dependency when is_map(dependency) ->
          Map.put(filters, :telemetry_revision_dependency, dependency)

        _other ->
          filters
      end

    RuntimeInvalidation.telemetry_revision_state_changed(
      filters,
      invalidation_opts(state)
    )
  end

  defp invalidate_events(contact, state) do
    RuntimeInvalidation.events_changed(
      %{organization_id: contact.organization_id, mission_id: contact.mission_id},
      invalidation_opts(state)
    )
  end

  defp enabled?(%{enabled?: enabled?}) when is_boolean(enabled?), do: enabled?

  defp invalidation_opts(%{runtime_cache: nil}), do: []

  defp invalidation_opts(%{runtime_cache: runtime_cache}), do: [runtime_cache: runtime_cache]

  defp with_configured_defaults(opts) do
    if Keyword.has_key?(opts, :enabled?) and Keyword.has_key?(opts, :runtime_cache) do
      opts
    else
      composition = RuntimeComposition.from_application()

      opts
      |> Keyword.put_new(:enabled?, composition.runtime_invalidation?)
      |> Keyword.put_new(:runtime_cache, composition.runtime_invalidation_cache)
    end
  end

  defp logical_source(adapter)
       when adapter in [:telemetry, :limits, :operational_observables, :events],
       do: adapter

  defp logical_source(_adapter), do: nil
end
