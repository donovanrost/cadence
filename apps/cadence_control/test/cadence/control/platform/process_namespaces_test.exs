defmodule Cadence.Platform.ProcessNamespacesTest do
  use ExUnit.Case, async: true

  alias Cadence.Control.Commanding.ProcessNamespace, as: Commanding
  alias Cadence.Control.FleetSupervisor.ProcessNamespace, as: Control
  alias Cadence.Data.ProcessNamespace, as: Runtime

  test "default names are the production names, byte for byte" do
    assert Map.from_struct(Control.default()) == %{
             root_supervisor: Cadence.Control.Supervisor,
             registry: Cadence.Control.Registry,
             mission_supervisor: Cadence.Control.MissionSupervisor,
             mission_recovery: Cadence.Control.Missions.Recovery,
             contact_fact_consumer: Cadence.Control.Commanding.ContactFactConsumer,
             runtime_fact_consumer: Cadence.Control.RuntimeFactConsumer,
             pass_results_close_out: Cadence.Control.PassResultsCloseOut
           }

    assert Map.from_struct(Runtime.default()) == %{
             root_supervisor: Cadence.Data.Runtime.Supervisor,
             registry: Cadence.Data.Runtime.Registry,
             mission_supervisor: Cadence.Data.Runtime.MissionSupervisor,
             capability_registry: Cadence.Data.Runtime.CapabilityRegistry
           }

    assert Map.from_struct(Commanding.default()) == %{
             root_supervisor: Cadence.Control.Commanding.DispatchSupervisor,
             registry: Cadence.Control.Commanding.DispatchRegistry,
             lane_supervisor: Cadence.Control.Commanding.LaneDispatcherSupervisor,
             dispatcher: Cadence.Control.Commanding.Dispatcher,
             verifier_scheduler: Cadence.Control.Commanding.VerifierScheduler
           }
  end

  test "via builds a Registry via-tuple on the plane registry" do
    assert Control.via(Control.default(), {:m, 1}) ==
             {:via, Registry, {Cadence.Control.Registry, {:m, 1}}}

    assert Runtime.via(Runtime.default(), :k) ==
             {:via, Registry, {Cadence.Data.Runtime.Registry, :k}}

    assert Commanding.via(Commanding.default(), :k) ==
             {:via, Registry, {Cadence.Control.Commanding.DispatchRegistry, :k}}
  end

  test "control's pass-results close-out is optional and defaults to nil" do
    ns =
      Control.new!(
        root_supervisor: :a,
        registry: :b,
        mission_supervisor: :c,
        mission_recovery: :d,
        contact_fact_consumer: :e,
        runtime_fact_consumer: :f
      )

    assert ns.pass_results_close_out == nil
  end

  test "required fields are enforced" do
    assert_raise ArgumentError, fn -> Runtime.new!(root_supervisor: :a) end
    assert_raise ArgumentError, fn -> Control.new!(%{registry: :a}) end
    assert_raise ArgumentError, fn -> Commanding.new!(registry: :a) end
  end

  test "control and runtime accept existing atoms only" do
    assert_raise ArgumentError, "registry must be an existing atom, got: \"x\"", fn ->
      Runtime.new!(
        root_supervisor: :a,
        registry: "x",
        mission_supervisor: :c,
        capability_registry: :d
      )
    end

    assert_raise ArgumentError, ~r/^root_supervisor must be an existing atom, got: /, fn ->
      Control.new!(
        root_supervisor: {:global, :a},
        registry: :b,
        mission_supervisor: :c,
        mission_recovery: :d,
        contact_fact_consumer: :e,
        runtime_fact_consumer: :f
      )
    end
  end

  test "commanding accepts registered server names except for the registry" do
    attrs = [
      root_supervisor: :a,
      registry: :b,
      lane_supervisor: {:global, :c},
      dispatcher: {:via, Registry, {:b, :d}},
      verifier_scheduler: :e
    ]

    assert %Commanding{lane_supervisor: {:global, :c}} = Commanding.new!(attrs)

    assert_raise ArgumentError, "registry must be an existing atom, got: {:global, :b}", fn ->
      Commanding.new!(Keyword.put(attrs, :registry, {:global, :b}))
    end

    assert_raise ArgumentError,
                 "dispatcher must be an existing atom or registered server name, got: \"x\"",
                 fn -> Commanding.new!(Keyword.put(attrs, :dispatcher, "x")) end
  end
end
