defmodule Cadence.Control.ScidRoutes.ReconcilerTest do
  @moduledoc """
  Control pushes a mission's SCID routes to the data plane: before a generation is applied, on a
  clock, when a craft's configuration changes and promptly after a refusal (only the refused
  endpoints are read again). The builder and the data plane are the reconciler's two collaborators,
  here fakes that report what they were asked.
  """
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias Cadence.Control.FleetSupervisor.ProcessNamespace
  alias Cadence.Control.ScidRoutes.Reconciler
  alias Cadence.MissionRuntime.Engine.Contracts.Facts
  alias Cadence.MissionRuntime.Engine.Contracts.MissionRuntimeSpec
  alias Cadence.MissionRuntime.Engine.Contracts.SourceRuntimeBases
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRefused
  alias Cadence.MissionRuntime.Protocol.Contracts.ScidRoutes
  alias Cadence.MissionRuntime.Protocol.Contracts.UpdateScidRoutes
  alias Cadence.Platform.ScopedReadUpdates

  @org "org-reconciler"

  setup do
    mission = "mission-scid-reconciler-#{System.unique_integer([:positive])}"
    test = self()
    counter = :counters.new(1, [])

    build = fn org, mission_id, endpoints, active ->
      send(test, {:built, org, mission_id, Enum.sort(endpoints), active})
      :counters.add(counter, 1, 1)
      generation = :counters.get(counter, 1)
      Map.new(endpoints, &{&1, ScidRoutes.new(&1, "sc-" <> &1, generation, [])})
    end

    update = fn _namespace, %UpdateScidRoutes{} = update ->
      send(test, {:pushed, update})
      {:ok, :newer}
    end

    start = fn extra ->
      opts =
        extra ++
          [mission_id: mission, build: build, update: update, tick_ms: 600_000, debounce_ms: 20]

      start_supervised!({Reconciler, opts})
    end

    %{mission: mission, start: start, namespace: ProcessNamespace.default()}
  end

  defp spec(mission, endpoints) do
    {:ok, bases} = SourceRuntimeBases.new(Map.new(endpoints, &{&1, %{runtime_plans: %{}}}))

    # The reconciler reads only these fields: `struct/2` doesn't ask for the rest of a spec.
    struct(MissionRuntimeSpec, %{
      activation_id: "a",
      organization_id: @org,
      mission_id: mission,
      generation: 1,
      source_runtime_bases: bases
    })
  end

  test "pushes the routes of every source endpoint of the generation, restricted to them", c do
    c.start.([])
    assert :ok = Reconciler.push(c.namespace, c.mission, spec(c.mission, ["e1", "e2"]))

    mission = c.mission
    active = MapSet.new(["e1", "e2"])
    assert_received {:built, @org, ^mission, ["e1", "e2"], ^active}

    assert_received {:pushed,
                     %UpdateScidRoutes{organization_id: @org, mission_id: ^mission} = push}

    assert push.basis.mission_id == c.mission
    assert Map.keys(push.basis.routes) == ["e1", "e2"]
    assert push.basis.routes["e1"].own_scid == 1
    assert Reconciler.snapshot(c.namespace, c.mission).pushes == 1
  end

  test "a refusal reads only the refused endpoint again and keeps the others' routes", c do
    c.start.([])
    :ok = Reconciler.push(c.namespace, c.mission, spec(c.mission, ["e1", "e2"]))
    assert_received {:pushed, _first}

    Facts.publish_scid_refused(%ScidRefused{
      organization_id: @org,
      mission_id: c.mission,
      source_endpoint_id: "e2",
      observed_at: DateTime.utc_now()
    })

    assert_receive {:built, @org, _mission, ["e2"], _active}, 1_000
    assert_receive {:pushed, push}, 1_000
    assert Map.keys(push.basis.routes) == ["e1", "e2"]
    assert push.basis.routes["e1"].own_scid == 1
    assert push.basis.routes["e2"].own_scid == 2
  end

  test "an edited craft's configuration pushes every endpoint again, coalesced", c do
    c.start.([])
    :ok = Reconciler.push(c.namespace, c.mission, spec(c.mission, ["e1", "e2"]))
    assert_received {:pushed, _first}

    for _edit <- 1..3,
        do: ScopedReadUpdates.publish(:spacecraft_configuration_changed, @org, c.mission)

    assert_receive {:built, @org, _mission, ["e1", "e2"], _active}, 1_000
    assert_receive {:pushed, _second}, 1_000
    refute_receive {:pushed, _third}, 200
  end

  test "the clock pushes, asking the data plane for the generation when told none", c do
    mission = c.mission

    c.start.(
      applied_spec: fn _namespace, ^mission -> {:ok, spec(mission, ["e1"])} end,
      tick_ms: 30
    )

    assert_receive {:built, @org, ^mission, ["e1"], _active}, 1_000
    assert_receive {:pushed, _first}, 1_000
    assert_receive {:pushed, _again}, 1_000
  end

  test "a clock with no generation running pushes nothing", c do
    c.start.(
      applied_spec: fn _namespace, _mission -> {:error, :mission_runtime_not_running} end,
      tick_ms: 20
    )

    refute_receive {:pushed, _}, 150
  end

  test "routes that cannot be built are reported, and the reconciler lives on", c do
    pid =
      c.start.(
        build: fn _org, _mission, _endpoints, _active -> raise "management unavailable" end
      )

    assert {:error, :build_failed} =
             Reconciler.push(c.namespace, c.mission, spec(c.mission, ["e1"]))

    assert Process.alive?(pid)
  end

  test "a mission with no reconciler running has nothing to push", c do
    assert :ok = Reconciler.push(c.namespace, c.mission, spec(c.mission, ["e1"]))
  end
end
