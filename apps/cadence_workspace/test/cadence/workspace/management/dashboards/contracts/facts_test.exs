defmodule Cadence.Workspace.DashboardDefinitions.Contracts.FactsTest do
  use Cadence.UnitCase, async: false

  alias Cadence.Workspace.Composition
  alias Cadence.Workspace.DashboardDefinitions.Contracts.Facts
  alias Cadence.Workspace.Dashboards.{RuntimeCache, RuntimeComposition, RuntimeFactConsumer}
  alias Cadence.Workspace.Dashboards.RuntimeInvalidation
  alias Cadence.Workspace.Dashboards.Supervisor, as: DashboardsSupervisor

  test "a version-changed fact reaches the dashboard runtime through its consumer" do
    cache = start_supervised!({RuntimeCache, name: nil})

    start_supervised!(
      {RuntimeFactConsumer, name: nil, enabled?: true, runtime_cache: RuntimeCache.client(cache)}
    )

    attach_invalidation_telemetry(self(), cache)

    assert :ok =
             Facts.publish_version_changed(%{
               organization_id: "org-dashboard-fact",
               mission_id: "mission-dashboard-fact",
               dashboard_id: "dashboard-dashboard-fact",
               document_version: 3,
               lifecycle_action: :published,
               source_version: nil
             })

    assert_receive {:runtime_invalidation_telemetry, _event, _measurements, metadata}
    assert metadata.boundary == :dashboard_version_changed
    assert metadata.filters.organization_id == "org-dashboard-fact"
    assert metadata.filters.dashboard_id == "dashboard-dashboard-fact"
    assert metadata.filters.document_version == 3
    assert metadata.filters.lifecycle_action == :published
  end

  test "the consumer is a child whenever invalidation is on, with the cache off too" do
    assert RuntimeFactConsumer in children(runtime_cache: false)
    refute RuntimeCache in children(runtime_cache: false)
    assert RuntimeFactConsumer in children(runtime_cache: false, runtime_invalidation?: true)
    refute RuntimeFactConsumer in children(runtime_cache: false, runtime_invalidation?: false)
  end

  defp children(opts) do
    composition =
      Composition.new!(dashboard_runtime_composition: RuntimeComposition.new!(opts))

    {:ok, {_flags, specs}} =
      DashboardsSupervisor.init(
        name: composition.dashboards_supervisor_name,
        runtime: composition.dashboard_runtime_composition,
        event_bus: composition.event_bus,
        fact_consumer_opts: composition.dashboard_runtime_fact_consumer_opts
      )

    Enum.map(specs, fn
      {module, _opts} -> module
      %{id: id} -> id
    end)
  end

  defp attach_invalidation_telemetry(test_pid, cache) do
    handler_id = "dashboard-version-fact-test-#{System.unique_integer([:positive])}"

    :ok =
      :telemetry.attach_many(
        handler_id,
        [RuntimeInvalidation.telemetry_event()],
        fn event, measurements, metadata, _config ->
          if metadata.runtime_cache == cache do
            send(test_pid, {:runtime_invalidation_telemetry, event, measurements, metadata})
          end
        end,
        nil
      )

    on_exit(fn -> :telemetry.detach(handler_id) end)
  end
end
