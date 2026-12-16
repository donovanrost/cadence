# planes:home root
# Drives several areas under the root's composed test configuration: an integration test (DEC-ORCH-29).
defmodule Cadence.Platform.ProcessNamespacesTest do
  use ExUnit.Case, async: true

  alias Cadence.Commanding.ProcessNamespace, as: Commanding
  alias Cadence.Contacts.ProcessNamespace, as: ContactsNamespace
  alias Cadence.Fleet.ProcessNamespace, as: Control
  alias Cadence.MissionRuntime.ProcessNamespace, as: Runtime

  test "default names are the production names, byte for byte" do
    assert Map.from_struct(Control.default()) == %{
             root_supervisor: Cadence.Fleet.Supervisor,
             registry: Cadence.Fleet.Registry,
             mission_supervisor: Cadence.Fleet.MissionSupervisor,
             mission_recovery: Cadence.Fleet.MissionControl.Recovery
           }

    assert Map.from_struct(ContactsNamespace.default()) == %{
             pass_results_close_out: Cadence.Contacts.PassResultsCloseOut
           }

    assert Map.from_struct(Runtime.default()) == %{
             root_supervisor: Cadence.MissionRuntime.Engine.Supervisor,
             registry: Cadence.MissionRuntime.Engine.Registry,
             mission_supervisor: Cadence.MissionRuntime.Engine.MissionSupervisor,
             capability_registry: Cadence.MissionRuntime.Engine.CapabilityRegistry
           }

    assert Map.from_struct(Commanding.default()) == %{
             root_supervisor: Cadence.Commanding.Queue.DispatchSupervisor,
             registry: Cadence.Commanding.Queue.DispatchRegistry,
             lane_supervisor: Cadence.Commanding.Queue.LaneDispatcherSupervisor,
             dispatcher: Cadence.Commanding.Queue.Dispatcher,
             verifier_scheduler: Cadence.Commanding.Queue.VerifierScheduler,
             contact_fact_consumer: Cadence.Commanding.Queue.ContactFactConsumer,
             runtime_fact_consumer: Cadence.Commanding.RuntimeFactConsumer
           }
  end

  test "via builds a Registry via-tuple on the plane registry" do
    assert Control.via(Control.default(), {:m, 1}) ==
             {:via, Registry, {Cadence.Fleet.Registry, {:m, 1}}}

    assert Runtime.via(Runtime.default(), :k) ==
             {:via, Registry, {Cadence.MissionRuntime.Engine.Registry, :k}}

    assert Commanding.via(Commanding.default(), :k) ==
             {:via, Registry, {Cadence.Commanding.Queue.DispatchRegistry, :k}}
  end

  test "contacts' pass-results close-out is optional and defaults to nil" do
    assert ContactsNamespace.new!([]).pass_results_close_out == nil
    assert ContactsNamespace.new!(pass_results_close_out: :a).pass_results_close_out == :a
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
        mission_recovery: :d
      )
    end
  end

  test "commanding accepts registered server names except for the registry" do
    attrs = [
      root_supervisor: :a,
      registry: :b,
      lane_supervisor: {:global, :c},
      dispatcher: {:via, Registry, {:b, :d}},
      verifier_scheduler: :e,
      contact_fact_consumer: :f,
      runtime_fact_consumer: {:global, :g}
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
