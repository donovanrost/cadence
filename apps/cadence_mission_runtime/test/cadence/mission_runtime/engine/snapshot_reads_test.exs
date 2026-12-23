defmodule Cadence.MissionRuntime.Engine.SnapshotReadsTest do
  @moduledoc """
  #1291: a snapshot read never starts runtime processes. #1298: neither does an event, a control
  input or a clock advance for a contact that isn't running. The contact, path and partition snapshots
  find what is running and say so when it isn't; they never start a mission's runtime tree, a
  contact or a partition owner.

  Real runtime: an isolated namespace's engine supervisor, mission runtime and coordinator.
  """
  use ExUnit.Case, async: true

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.MissionRuntime.Engine
  alias Cadence.MissionRuntime.Engine.Contracts.MissionRuntimeSpec
  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.{MissionCoordinator, MissionRuntime, PartitionOwner}
  alias Cadence.MissionRuntime.MissionGenerations
  alias Cadence.MissionRuntime.ProcessNamespace
  alias Cadence.TestSupport.MissionModelBuilders

  @mission "snapshot-reads-mission"
  @contact "snapshot-reads-contact"
  @path "snapshot-reads-path"
  @namespace %ProcessNamespace{
    root_supervisor: __MODULE__.Root,
    registry: __MODULE__.Registry,
    mission_supervisor: __MODULE__.Missions,
    capability_registry: __MODULE__.Capabilities
  }

  setup do
    start_supervised!(
      {Engine.Supervisor,
       process_namespace: @namespace,
       resource_children: [],
       mission_runtime_opts: [persist_runtime_records?: false],
       profiler: :disabled}
    )

    %{alpha: PartitionKey.new(%{affinity: :source_endpoint, value: "alpha"})}
  end

  test "a mission whose runtime isn't running reads as not running and is not started", ctx do
    assert {:error, :mission_runtime_not_running} =
             Engine.realized_contact_snapshot(@namespace, @mission, @contact)

    assert {:error, :mission_runtime_not_running} =
             Engine.path_runtime_snapshot(@namespace, @mission, @contact, @path)

    assert {:error, :mission_runtime_not_running} =
             Engine.partition_snapshot(@namespace, @mission, ctx.alpha)

    assert Engine.running_mission_ids(@namespace) == []
    assert DynamicSupervisor.which_children(@namespace.mission_supervisor) == []
  end

  # #1298: an event, a control input or a clock advance for a contact on a stopped mission finds
  # nothing running and starts nothing.
  test "contact events, inputs and clock advances on a stopped mission start nothing" do
    assert {:error, :mission_runtime_not_running} =
             Engine.handle_path_transport_event(
               @namespace,
               @mission,
               @contact,
               @path,
               "snapshot-reads-binding",
               :stray_event,
               []
             )

    assert {:error, :mission_runtime_not_running} =
             Engine.handle_path_control_input(
               @namespace,
               @mission,
               @contact,
               @path,
               "snapshot-reads-binding",
               :stray_input,
               []
             )

    assert {:error, :mission_runtime_not_running} =
             Engine.advance_realized_contact_time(
               @namespace,
               @mission,
               @contact,
               ~U[2026-12-22 00:00:00Z]
             )

    assert Engine.running_mission_ids(@namespace) == []
    assert DynamicSupervisor.which_children(@namespace.mission_supervisor) == []
  end

  test "contact events on a running mission without the contact start no contact" do
    assert {:ok, _applied} = MissionGenerations.apply(@namespace, runtime_spec())
    contacts = MissionRuntime.realized_contact_supervisor_name(@namespace, @mission)

    assert {:error, :realized_contact_runtime_not_running} =
             Engine.handle_path_transport_event(
               @namespace,
               @mission,
               @contact,
               @path,
               "snapshot-reads-binding",
               :stray_event,
               []
             )

    assert {:error, :realized_contact_runtime_not_running} =
             Engine.advance_realized_contact_time(
               @namespace,
               @mission,
               @contact,
               ~U[2026-12-22 00:00:00Z]
             )

    assert DynamicSupervisor.which_children(contacts) == []
  end

  test "a running mission's snapshots start no contact and no partition owner", ctx do
    assert {:ok, _applied} = MissionGenerations.apply(@namespace, runtime_spec())
    assert Engine.running_mission_ids(@namespace) == [@mission]
    contacts = MissionRuntime.realized_contact_supervisor_name(@namespace, @mission)
    partitions = MissionRuntime.partition_supervisor_name(@namespace, @mission)
    assert DynamicSupervisor.which_children(contacts) == []
    assert DynamicSupervisor.which_children(partitions) == []

    assert {:error, :realized_contact_runtime_not_running} =
             Engine.realized_contact_snapshot(@namespace, @mission, @contact)

    assert {:error, :realized_contact_runtime_not_running} =
             Engine.path_runtime_snapshot(@namespace, @mission, @contact, @path)

    assert {:error, :partition_not_running} =
             Engine.partition_snapshot(@namespace, @mission, ctx.alpha)

    assert DynamicSupervisor.which_children(contacts) == []
    assert DynamicSupervisor.which_children(partitions) == []

    assert PartitionOwner.lookup(@namespace, @mission, ctx.alpha) ==
             {:error, :partition_not_running}

    assert Engine.realized_contact_running?(@namespace, @mission, @contact) == false
  end

  test "a running partition owner is read without the coordinator starting another", ctx do
    assert {:ok, _applied} = MissionGenerations.apply(@namespace, runtime_spec())
    # The coordinator's routed request starts the owner on demand (as ingress does).
    assert {:ok, _routed} = MissionCoordinator.partition_snapshot(@namespace, @mission, ctx.alpha)
    assert {:ok, owner} = PartitionOwner.lookup(@namespace, @mission, ctx.alpha)

    assert {:ok, %{generation: 1}} = Engine.partition_snapshot(@namespace, @mission, ctx.alpha)
    assert PartitionOwner.lookup(@namespace, @mission, ctx.alpha) == {:ok, owner}

    partitions = MissionRuntime.partition_supervisor_name(@namespace, @mission)
    assert [{_id, ^owner, _type, _modules}] = DynamicSupervisor.which_children(partitions)
  end

  defp runtime_spec do
    binding = BindingSet.new(%{mission_id: @mission, binding_set_id: "basis", version: 1})
    {:ok, compilation} = MissionModelBuilders.compile_empty_model(@mission)

    {:ok, spec} =
      MissionRuntimeSpec.new(%{
        activation_id: "initial",
        mission_id: @mission,
        generation: 1,
        binding_set_id: binding.binding_set_id,
        binding_set_version: binding.version,
        binding_set_content_sha256: MissionRuntimeSpec.content_sha256(binding),
        binding_set: binding,
        mission_model_revision_id: compilation.revision.revision_id,
        mission_model_content_sha256: compilation.revision.content_sha256,
        runtime_plans: compilation.plans,
        activated_at: ~U[2026-12-22 12:00:00Z]
      })

    spec
  end
end
