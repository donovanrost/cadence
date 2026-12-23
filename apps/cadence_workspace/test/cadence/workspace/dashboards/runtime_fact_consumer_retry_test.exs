defmodule Cadence.Workspace.Dashboards.RuntimeFactConsumerRetryTest do
  @moduledoc """
  QA-4802: an invalidation that fails is kept and applied again, for every kind of fact (the
  telemetry write has its own retry in `RuntimeFactConsumerTest`). The cache is suspended with a
  short invalidate timeout, so the first attempt fails; once it answers, a retry applies the fact
  and announces it.
  """
  use Cadence.UnitCase, async: true

  alias Cadence.Contacts.Schedule.Contracts.{RealizedContact, ScheduledContact}
  alias Cadence.DataConnections.DataSources.Contracts.DataSourceEvent
  alias Cadence.DataConnections.SourceHealth.Contracts.SourceHealthEvent
  alias Cadence.DataConnections.SourceWatermarks.Contracts.SourceWatermarkEvent
  alias Cadence.Flight.DataSources.DataBindingEvent
  alias Cadence.Models.Catalog.Contracts.Revision
  alias Cadence.Platform.EventBus
  alias Cadence.Telemetry.Limits.Contracts.DefinitionLifecycleEvent

  alias Cadence.Telemetry.Storage.Contracts.{
    ObservationIdentitySelectionChanged,
    ObservationIdentityStateChanged
  }

  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeFactConsumer, RuntimeInvalidation}

  @boundary RuntimeInvalidation.telemetry_event()

  # {kind, the boundary its invalidation announces}
  @kinds [
    dashboard_version: :dashboard_version_changed,
    catalog_revision: :catalog_revision_changed,
    limit_definition: :limit_definition_changed,
    data_source: :data_source_binding_changed,
    data_binding: :data_source_binding_changed,
    source_health: :source_health_changed,
    source_watermark: :source_watermark_changed,
    revision_selection: :telemetry_revision_state_changed,
    revision_state: :telemetry_revision_state_changed,
    scheduled_contact: :events_changed,
    realized_contact: :events_changed
  ]

  defp fact(:dashboard_version, ids),
    do: {:dashboard_version_changed, Map.put(ids, :dashboard_id, "dashboard-1")}

  defp fact(:catalog_revision, ids), do: struct(Revision, ids)
  defp fact(:limit_definition, ids), do: struct(DefinitionLifecycleEvent, ids)
  defp fact(:data_source, ids), do: struct(DataSourceEvent, ids)
  defp fact(:data_binding, ids), do: struct(DataBindingEvent, ids)
  defp fact(:source_health, ids), do: struct(SourceHealthEvent, ids)
  defp fact(:source_watermark, ids), do: struct(SourceWatermarkEvent, ids)
  defp fact(:revision_selection, ids), do: struct(ObservationIdentitySelectionChanged, ids)
  defp fact(:revision_state, ids), do: struct(ObservationIdentityStateChanged, ids)
  defp fact(:scheduled_contact, ids), do: struct(ScheduledContact, ids)
  defp fact(:realized_contact, ids), do: struct(RealizedContact, ids)

  setup do
    suffix = System.unique_integer([:positive])
    org = "org_#{suffix}"
    ref = make_ref()
    me = self()

    :telemetry.attach(
      {__MODULE__, ref},
      @boundary,
      fn _event, _measurements, metadata, _config ->
        if metadata.filters[:organization_id] == org, do: send(me, {ref, metadata.boundary})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach({__MODULE__, ref}) end)

    cache = start_supervised!({RuntimeCache, name: nil})
    client = RuntimeCache.client(cache, invalidate_timeout_ms: 20)
    bus = start_supervised!({EventBus, name: nil, delivery: :sync, before_notify: nil}, id: :bus)

    # The window is an hour: the retry runs when the test says so.
    consumer =
      start_supervised!(
        {RuntimeFactConsumer,
         name: :"retry_consumer_#{suffix}",
         event_bus: bus,
         runtime_cache: client,
         enabled?: true,
         window_ms: 3_600_000}
      )

    %{
      cache: cache,
      consumer: consumer,
      ref: ref,
      ids: %{organization_id: org, mission_id: "mission_#{suffix}"}
    }
  end

  for {kind, boundary} <- @kinds do
    @tag capture_log: true
    test "a failed #{kind} invalidation is retried and then announced", ctx do
      fact = fact(unquote(kind), ctx.ids)

      :sys.suspend(ctx.cache)
      GenServer.cast(ctx.consumer, {:cadence_fact, :test, fact})
      # Handled (and failed) before the cache comes back.
      _state = :sys.get_state(ctx.consumer)
      ref = ctx.ref
      refute_received {^ref, _boundary}

      :sys.resume(ctx.cache)
      send(ctx.consumer, :retry)
      _state = :sys.get_state(ctx.consumer)

      assert_received {^ref, unquote(boundary)}

      # Applied: another retry has nothing left to do.
      send(ctx.consumer, :retry)
      _state = :sys.get_state(ctx.consumer)
      refute_received {^ref, _boundary}
    end
  end

  @tag capture_log: true
  test "a fact that still fails stays for the next retry", ctx do
    fact = fact(:catalog_revision, ctx.ids)

    :sys.suspend(ctx.cache)
    GenServer.cast(ctx.consumer, {:cadence_fact, :test, fact})
    send(ctx.consumer, :retry)
    _state = :sys.get_state(ctx.consumer)
    ref = ctx.ref
    refute_received {^ref, _boundary}

    :sys.resume(ctx.cache)
    send(ctx.consumer, :retry)
    _state = :sys.get_state(ctx.consumer)
    assert_received {^ref, :catalog_revision_changed}
  end

  describe "the retry set is bounded (QA-4805)" do
    setup ctx do
      bounded =
        start_supervised!(
          {RuntimeFactConsumer,
           name: :"bounded_consumer_#{System.unique_integer([:positive])}",
           event_bus:
             start_supervised!({EventBus, name: nil, delivery: :sync, before_notify: nil},
               id: :bus2
             ),
           runtime_cache: RuntimeCache.client(ctx.cache, invalidate_timeout_ms: 20),
           enabled?: true,
           window_ms: 3_600_000,
           max_retry_facts: 3,
           max_retry_attempts: 2},
          id: :bounded
        )

      %{bounded: bounded}
    end

    defp source_event(ctx, n),
      do: fact(:data_source, Map.put(ctx.ids, :data_source_event_id, "event-#{n}"))

    defp retry_state(consumer), do: :sys.get_state(consumer).retry

    @tag capture_log: true
    test "past the cap the facts become one widened fact per kind and mission, kept until applied",
         ctx do
      :sys.suspend(ctx.cache)
      for n <- 1..8, do: GenServer.cast(ctx.bounded, {:cadence_fact, :test, source_event(ctx, n)})

      assert %{facts: facts, widened: widened} = retry_state(ctx.bounded)
      assert map_size(facts) <= 3
      assert MapSet.size(widened) == 1

      # An exact fact the widened one covers adds nothing.
      GenServer.cast(ctx.bounded, {:cadence_fact, :test, source_event(ctx, 9)})
      assert %{widened: ^widened} = retry_state(ctx.bounded)

      # The cache is still down: nothing is dropped.
      send(ctx.bounded, :retry)
      assert %{widened: still} = retry_state(ctx.bounded)
      assert MapSet.equal?(still, widened)

      :sys.resume(ctx.cache)
      send(ctx.bounded, :retry)
      assert %{facts: left, widened: none} = retry_state(ctx.bounded)
      assert map_size(left) == 0 and MapSet.size(none) == 0

      ref = ctx.ref
      assert_received {^ref, :data_source_binding_changed}
    end

    @tag capture_log: true
    test "a fact that keeps failing is widened after its attempts, not retried as itself forever",
         ctx do
      :sys.suspend(ctx.cache)
      GenServer.cast(ctx.bounded, {:cadence_fact, :test, source_event(ctx, 1)})
      assert %{facts: %{} = facts} = retry_state(ctx.bounded)
      assert map_size(facts) == 1

      send(ctx.bounded, :retry)
      send(ctx.bounded, :retry)
      assert %{facts: after_attempts, widened: widened} = retry_state(ctx.bounded)
      assert map_size(after_attempts) == 0
      assert MapSet.size(widened) == 1

      :sys.resume(ctx.cache)
      send(ctx.bounded, :retry)
      assert %{widened: none} = retry_state(ctx.bounded)
      assert MapSet.size(none) == 0

      ref = ctx.ref
      assert_received {^ref, :data_source_binding_changed}
    end
  end
end
