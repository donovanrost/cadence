defmodule Cadence.MissionRuntime.Engine do
  @moduledoc """
  Supervised data-plane boundary for mission and partition execution.
  """

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Dispatch.Contracts.DispatchDecision
  alias Cadence.MissionRuntime.Engine.Cluster
  alias Cadence.MissionRuntime.Engine.ContactApi
  alias Cadence.MissionRuntime.Engine.ContactCoordinator
  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.Contracts.RealizedContactRuntimeSpec
  alias Cadence.MissionRuntime.Engine.Drain
  alias Cadence.MissionRuntime.Engine.MissionCoordinator
  alias Cadence.MissionRuntime.Engine.MissionRuntime
  alias Cadence.MissionRuntime.Engine.PartitionOwner
  alias Cadence.MissionRuntime.Engine.RealizedContactRuntime
  alias Cadence.MissionRuntime.Engine.RelayHandoff
  alias Cadence.MissionRuntime.ProcessNamespace
  alias Cadence.MissionRuntime.Protocol.Contracts.PacketRecord
  alias Cadence.MissionRuntime.Protocol.Contracts.ProtocolAnomaly
  alias Cadence.MissionRuntime.Protocol.Contracts.TransferFrameRecord
  alias Cadence.Semantics.Result

  @typedoc """
  What a partition owner returns for one raw evidence (`PartitionOwner.process_decoded/4`), with
  `relayed_results` added by `RelayHandoff` when the evidence carried another craft's packets.

  `outputs` are what the dispatched handlers produced, annotated with the mission-model basis,
  plus the derived samples the semantic runtime computed; `semantic_result` is the semantic
  runtime's verdict on them. Persistence accepts only `Cadence.MissionRuntime.Engine.Contracts.Sample` outputs.
  """
  @type processing_result :: %{
          required(:raw_evidence) => RawEvidence.t(),
          required(:packet_records) => [PacketRecord.t()],
          required(:relayed_packet_records) => [PacketRecord.t()],
          required(:transfer_frame_records) => [TransferFrameRecord.t()],
          required(:protocol_anomalies) => [ProtocolAnomaly.t()],
          required(:resume_offset) => non_neg_integer() | nil,
          required(:applied_through) => non_neg_integer() | nil,
          required(:incomplete) =>
            %{frame_bytes: non_neg_integer(), packet_octets: non_neg_integer()} | nil,
          required(:scid_check) => map() | nil,
          required(:dispatch_decisions) => [DispatchDecision.t()],
          required(:outputs) => [term()],
          required(:semantic_result) => Result.t(),
          required(:effect_ordinals) => %{optional(binary()) => pos_integer()},
          required(:observation_context) => map(),
          required(:alarm_rules) => map(),
          required(:runtime_records) => map(),
          optional(:relayed_results) => [map()]
        }

  @doc "Drains local contacts and journals while database and archive resources remain available."
  def drain(namespace \\ ProcessNamespace.default()), do: Drain.run(namespace)

  @spec ensure_mission_started(binary()) :: {:ok, pid()} | {:error, term()}
  def ensure_mission_started(mission_id) when is_binary(mission_id),
    do: ensure_mission_started(ProcessNamespace.default(), mission_id)

  @spec ensure_mission_started(ProcessNamespace.t(), binary()) :: {:ok, pid()} | {:error, term()}
  def ensure_mission_started(%ProcessNamespace{} = process_namespace, mission_id)
      when is_binary(mission_id) do
    if Cadence.Platform.Drain.draining?() do
      case runtime_pid(process_namespace, mission_id) do
        nil -> {:error, :cadence_draining}
        pid -> {:ok, pid}
      end
    else
      case runtime_pid(process_namespace, mission_id) do
        nil -> do_ensure_mission_started(process_namespace, mission_id)
        pid -> ready_mission_runtime(process_namespace, pid)
      end
    end
  end

  defp ready_mission_runtime(_process_namespace, pid) do
    # Global registration precedes supervisor initialization. The supervisor
    # handles this call only after admission and coordinator startup completes.
    Supervisor.which_children(pid)
    {:ok, pid}
  catch
    :exit, reason -> {:error, {:mission_runtime_unavailable, reason}}
  end

  defp do_ensure_mission_started(process_namespace, mission_id) do
    restart =
      if Cluster.config(process_namespace), do: :temporary, else: :permanent

    child_spec =
      Supervisor.child_spec({MissionRuntime, mission_id},
        id: {:mission_runtime, mission_id},
        restart: restart
      )

    case DynamicSupervisor.start_child(process_namespace.mission_supervisor, child_spec) do
      {:ok, mission_runtime} ->
        ready_mission_runtime(process_namespace, mission_runtime)

      {:error, {:already_started, mission_runtime}} ->
        ready_mission_runtime(process_namespace, mission_runtime)

      {:error, {:already_present, _child_spec}} ->
        case runtime_pid(process_namespace, mission_id) do
          nil -> {:error, :mission_runtime_not_running}
          mission_runtime -> {:ok, mission_runtime}
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  @spec stop_mission(binary()) :: :ok | {:error, term()}
  def stop_mission(mission_id) when is_binary(mission_id),
    do: stop_mission(ProcessNamespace.default(), mission_id)

  @spec stop_mission(ProcessNamespace.t(), binary()) :: :ok | {:error, term()}
  def stop_mission(%ProcessNamespace{} = process_namespace, mission_id)
      when is_binary(mission_id) do
    case runtime_pid(process_namespace, mission_id) do
      nil ->
        :ok

      mission_runtime ->
        with :ok <- quiesce_realized_contacts(process_namespace, mission_id) do
          stop_mission_runtime(process_namespace, mission_id, mission_runtime)
        end
    end
  end

  @spec running_mission_ids() :: [binary()]
  def running_mission_ids, do: running_mission_ids(ProcessNamespace.default())

  @spec running_mission_ids(ProcessNamespace.t()) :: [binary()]
  def running_mission_ids(%ProcessNamespace{} = process_namespace) do
    case Process.whereis(process_namespace.registry) do
      registry when is_pid(registry) ->
        process_namespace
        |> Cluster.select([
          {{{:mission_runtime, :"$1"}, :"$2", :_}, [], [{{:"$1", :"$2"}}]}
        ])
        |> Enum.filter(fn {_mission_id, mission_runtime} ->
          node(mission_runtime) != node() or Process.alive?(mission_runtime)
        end)
        |> Enum.map(fn {mission_id, _mission_runtime} -> mission_id end)
        |> Enum.uniq()
        |> Enum.sort()

      nil ->
        []
    end
  rescue
    ArgumentError -> []
  catch
    :exit, _reason -> []
  end

  @spec stop_all_missions() :: :ok
  def stop_all_missions, do: stop_all_missions(ProcessNamespace.default())

  @spec stop_all_missions(ProcessNamespace.t()) :: :ok
  def stop_all_missions(%ProcessNamespace{} = process_namespace) do
    Enum.each(running_mission_ids(process_namespace), &stop_mission(process_namespace, &1))

    terminate_unregistered_mission_runtimes(process_namespace)

    :ok
  end

  @spec process_telemetry_ingress(RawEvidence.t()) ::
          {:ok, processing_result()} | {:error, term()}
  def process_telemetry_ingress(%RawEvidence{} = raw_evidence) do
    process_telemetry_ingress(ProcessNamespace.default(), raw_evidence)
  end

  @spec process_telemetry_ingress(ProcessNamespace.t(), RawEvidence.t()) ::
          {:ok, processing_result()} | {:error, term()}
  def process_telemetry_ingress(
        %ProcessNamespace{} = process_namespace,
        %RawEvidence{} = raw_evidence
      ) do
    with {:ok, _mission_runtime} <-
           ensure_mission_started(process_namespace, raw_evidence.mission_id),
         {:ok, result} <-
           MissionCoordinator.process_telemetry_ingress(
             process_namespace,
             raw_evidence.mission_id,
             raw_evidence
           ) do
      RelayHandoff.run(process_namespace, raw_evidence, result)
    end
  end

  @doc """
  The running partition owner's snapshot. A read: it starts nothing (#1291). A mission runtime
  that isn't running answers `{:error, :mission_runtime_not_running}` and a partition whose owner
  isn't running `{:error, :partition_not_running}`; partitions start on ingress.
  """
  @spec partition_snapshot(binary(), PartitionKey.t() | binary()) ::
          {:ok, map()} | {:error, term()}
  def partition_snapshot(mission_id, %PartitionKey{} = partition_key)
      when is_binary(mission_id) do
    partition_snapshot(ProcessNamespace.default(), mission_id, partition_key)
  end

  def partition_snapshot(mission_id, partition_value)
      when is_binary(mission_id) and is_binary(partition_value) do
    partition_snapshot(
      ProcessNamespace.default(),
      mission_id,
      PartitionKey.new(%{affinity: :source_endpoint, value: partition_value})
    )
  end

  @spec partition_snapshot(ProcessNamespace.t(), binary(), PartitionKey.t() | binary()) ::
          {:ok, map()} | {:error, term()}
  def partition_snapshot(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        %PartitionKey{} = partition_key
      )
      when is_binary(mission_id) do
    with {:ok, _mission_runtime} <- running_mission(process_namespace, mission_id),
         {:ok, partition_owner} <-
           PartitionOwner.lookup(process_namespace, mission_id, partition_key) do
      PartitionOwner.snapshot(partition_owner)
    end
  end

  def partition_snapshot(process_namespace, mission_id, partition_value)
      when is_struct(process_namespace, ProcessNamespace) and is_binary(mission_id) and
             is_binary(partition_value) do
    partition_snapshot(
      process_namespace,
      mission_id,
      PartitionKey.new(%{affinity: :source_endpoint, value: partition_value})
    )
  end

  @doc false
  @spec start_realized_contact(RealizedContactRuntimeSpec.t()) :: {:ok, pid()} | {:error, term()}
  def start_realized_contact(%RealizedContactRuntimeSpec{} = realized_contact) do
    start_realized_contact(ProcessNamespace.default(), realized_contact)
  end

  @doc false
  @spec start_realized_contact(ProcessNamespace.t(), RealizedContactRuntimeSpec.t()) ::
          {:ok, pid()} | {:error, term()}
  def start_realized_contact(
        %ProcessNamespace{} = process_namespace,
        %RealizedContactRuntimeSpec{} = realized_contact
      ) do
    if Cadence.Platform.Drain.draining?() do
      {:error, :cadence_draining}
    else
      do_start_realized_contact(process_namespace, realized_contact)
    end
  end

  defp do_start_realized_contact(process_namespace, realized_contact) do
    with {:ok, _mission_runtime} <-
           ensure_mission_started(process_namespace, realized_contact.mission_id) do
      child_spec =
        Supervisor.child_spec(
          {RealizedContactRuntime, realized_contact},
          id: {:realized_contact_runtime, realized_contact.realized_contact_id}
        )

      case DynamicSupervisor.start_child(
             MissionRuntime.realized_contact_supervisor_name(
               process_namespace,
               realized_contact.mission_id
             ),
             child_spec
           ) do
        {:ok, realized_contact_runtime} ->
          {:ok, realized_contact_runtime}

        {:error, {:already_started, realized_contact_runtime}} ->
          {:ok, realized_contact_runtime}

        {:error, {:already_present, _child_spec}} ->
          realized_contact_runtime(
            process_namespace,
            realized_contact.mission_id,
            realized_contact.realized_contact_id
          )

        {:error,
         {:shutdown,
          {:failed_to_start_child, Cadence.MissionRuntime.Engine.ContactCoordinator, reason}}} ->
          {:error, reason}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  @spec stop_realized_contact(binary(), binary()) :: :ok | {:error, term()}
  def stop_realized_contact(mission_id, realized_contact_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    stop_realized_contact_sync(ProcessNamespace.default(), mission_id, realized_contact_id)
  end

  @spec stop_realized_contact(ProcessNamespace.t(), binary(), binary()) ::
          :ok | {:error, term()}
  def stop_realized_contact(process_namespace, mission_id, realized_contact_id)
      when is_struct(process_namespace, ProcessNamespace) and is_binary(mission_id) and
             is_binary(realized_contact_id) do
    stop_realized_contact_sync(process_namespace, mission_id, realized_contact_id)
  end

  @spec stop_realized_contact_sync(binary(), binary()) :: :ok | {:error, term()}
  def stop_realized_contact_sync(mission_id, realized_contact_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    stop_realized_contact_sync(ProcessNamespace.default(), mission_id, realized_contact_id)
  end

  @spec stop_realized_contact_sync(ProcessNamespace.t(), binary(), binary()) ::
          :ok | {:error, term()}
  def stop_realized_contact_sync(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    case realized_contact_runtime(process_namespace, mission_id, realized_contact_id) do
      {:ok, realized_contact_runtime} ->
        stop_realized_contact_runtime(
          process_namespace,
          mission_id,
          realized_contact_id,
          realized_contact_runtime
        )

      {:error, :realized_contact_runtime_not_running} ->
        :ok
    end
  end

  @doc """
  Quiesces a realized contact's runtime and waits however long its drain takes (DECISIONS #71:
  only a contact settler calls this, never the contact scheduler). `:ok` when it isn't running.
  """
  @spec quiesce_realized_contact(ProcessNamespace.t(), binary(), binary()) ::
          :ok | {:error, term()}
  def quiesce_realized_contact(
        %ProcessNamespace{} = process_namespace \\ ProcessNamespace.default(),
        mission_id,
        realized_contact_id
      )
      when is_binary(mission_id) and is_binary(realized_contact_id),
      do: quiesce_realized_contact_runtime(process_namespace, mission_id, realized_contact_id)

  @doc """
  Stops a realized contact's runtime without quiescing it (DECISIONS #71): its ingress journal
  is durable and keeps what it hasn't stored. `:ok` when it isn't running.
  """
  @spec terminate_realized_contact(ProcessNamespace.t(), binary(), binary()) ::
          :ok | {:error, term()}
  def terminate_realized_contact(
        %ProcessNamespace{} = process_namespace \\ ProcessNamespace.default(),
        mission_id,
        realized_contact_id
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    case realized_contact_runtime(process_namespace, mission_id, realized_contact_id) do
      {:ok, runtime} ->
        stop_registered_child(
          MissionRuntime.realized_contact_supervisor_name(process_namespace, mission_id),
          runtime,
          fn -> realized_contact_running?(process_namespace, mission_id, realized_contact_id) end,
          :realized_contact_stop_timeout
        )

      {:error, :realized_contact_runtime_not_running} ->
        :ok
    end
  end

  @doc "The ids of the mission's realized contacts whose runtime is running."
  @spec running_realized_contact_ids(ProcessNamespace.t(), binary()) :: [binary()]
  def running_realized_contact_ids(
        %ProcessNamespace{} = process_namespace \\ ProcessNamespace.default(),
        mission_id
      )
      when is_binary(mission_id) do
    process_namespace
    |> Cluster.select([
      {{{:realized_contact_runtime, mission_id, :"$1"}, :_, :_}, [], [:"$1"]}
    ])
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  The running contact's snapshot: its lifecycle and every path's. A read: it starts nothing
  (#1291). A mission runtime that isn't running answers `{:error, :mission_runtime_not_running}`
  and a contact whose coordinator isn't running `{:error, :realized_contact_runtime_not_running}`.
  """
  @spec realized_contact_snapshot(binary(), binary()) :: {:ok, map()} | {:error, term()}
  def realized_contact_snapshot(mission_id, realized_contact_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    realized_contact_snapshot(ProcessNamespace.default(), mission_id, realized_contact_id)
  end

  @spec realized_contact_snapshot(ProcessNamespace.t(), binary(), binary()) ::
          {:ok, map()} | {:error, term()}
  def realized_contact_snapshot(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    with {:ok, coordinator} <-
           running_contact_coordinator(process_namespace, mission_id, realized_contact_id) do
      ContactCoordinator.snapshot(coordinator)
    end
  end

  @doc """
  One path of the running contact, with its provider and transport runtimes. A read: it starts
  nothing (#1291), answering as `realized_contact_snapshot/3` does when the mission runtime or the
  contact isn't running, and `{:error, {:path_runtime_not_running, path_id}}` for a path that isn't.
  """
  @spec path_runtime_snapshot(binary(), binary(), binary()) :: {:ok, map()} | {:error, term()}
  def path_runtime_snapshot(mission_id, realized_contact_id, path_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) do
    path_runtime_snapshot(ProcessNamespace.default(), mission_id, realized_contact_id, path_id)
  end

  @spec path_runtime_snapshot(ProcessNamespace.t(), binary(), binary(), binary()) ::
          {:ok, map()} | {:error, term()}
  def path_runtime_snapshot(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) do
    with {:ok, coordinator} <-
           running_contact_coordinator(process_namespace, mission_id, realized_contact_id) do
      ContactCoordinator.path_snapshot(coordinator, path_id)
    end
  end

  @spec handle_path_transport_event(binary(), binary(), binary(), binary(), term(), keyword()) ::
          {:ok, [term()]} | {:error, term()}
  def handle_path_transport_event(
        mission_id,
        realized_contact_id,
        path_id,
        transport_binding_id,
        event,
        opts \\ []
      )

  def handle_path_transport_event(
        mission_id,
        realized_contact_id,
        path_id,
        transport_binding_id,
        event,
        opts
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) and
             is_binary(transport_binding_id) and is_list(opts) do
    handle_path_transport_event(
      ProcessNamespace.default(),
      mission_id,
      realized_contact_id,
      path_id,
      transport_binding_id,
      event,
      opts
    )
  end

  @spec handle_path_transport_event(
          ProcessNamespace.t(),
          binary(),
          binary(),
          binary(),
          binary(),
          term()
        ) :: {:ok, [term()]} | {:error, term()}
  def handle_path_transport_event(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id,
        transport_binding_id,
        event
      ) do
    handle_path_transport_event(
      process_namespace,
      mission_id,
      realized_contact_id,
      path_id,
      transport_binding_id,
      event,
      []
    )
  end

  @spec handle_path_transport_event(
          ProcessNamespace.t(),
          binary(),
          binary(),
          binary(),
          binary(),
          term(),
          keyword()
        ) :: {:ok, [term()]} | {:error, term()}
  def handle_path_transport_event(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id,
        transport_binding_id,
        event,
        opts
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) and
             is_binary(transport_binding_id) and is_list(opts) do
    with {:ok, _mission_runtime} <- ensure_mission_started(process_namespace, mission_id),
         {:ok, realized_contact_runtime} <-
           realized_contact_coordinator(process_namespace, mission_id, realized_contact_id) do
      ContactCoordinator.handle_transport_event(
        realized_contact_runtime,
        path_id,
        transport_binding_id,
        event,
        opts
      )
    end
  end

  @spec handle_path_control_input(binary(), binary(), binary(), binary(), term(), keyword()) ::
          {:ok, [term()]} | {:error, term()}
  def handle_path_control_input(
        mission_id,
        realized_contact_id,
        path_id,
        transport_binding_id,
        control_input,
        opts \\ []
      )

  def handle_path_control_input(
        mission_id,
        realized_contact_id,
        path_id,
        transport_binding_id,
        control_input,
        opts
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) and
             is_binary(transport_binding_id) and is_list(opts) do
    handle_path_control_input(
      ProcessNamespace.default(),
      mission_id,
      realized_contact_id,
      path_id,
      transport_binding_id,
      control_input,
      opts
    )
  end

  @spec handle_path_control_input(
          ProcessNamespace.t(),
          binary(),
          binary(),
          binary(),
          binary(),
          term()
        ) :: {:ok, [term()]} | {:error, term()}
  def handle_path_control_input(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id,
        transport_binding_id,
        control_input
      ) do
    handle_path_control_input(
      process_namespace,
      mission_id,
      realized_contact_id,
      path_id,
      transport_binding_id,
      control_input,
      []
    )
  end

  @spec handle_path_control_input(
          ProcessNamespace.t(),
          binary(),
          binary(),
          binary(),
          binary(),
          term(),
          keyword()
        ) :: {:ok, [term()]} | {:error, term()}
  def handle_path_control_input(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        path_id,
        transport_binding_id,
        control_input,
        opts
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) and is_binary(path_id) and
             is_binary(transport_binding_id) and is_list(opts) do
    with {:ok, _mission_runtime} <- ensure_mission_started(process_namespace, mission_id),
         {:ok, realized_contact_runtime} <-
           realized_contact_coordinator(process_namespace, mission_id, realized_contact_id) do
      ContactCoordinator.handle_control_input(
        realized_contact_runtime,
        path_id,
        transport_binding_id,
        control_input,
        opts
      )
    end
  end

  @spec advance_realized_contact_time(binary(), binary(), DateTime.t()) :: :ok | {:error, term()}
  def advance_realized_contact_time(mission_id, realized_contact_id, %DateTime{} = target_time)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    advance_realized_contact_time(
      ProcessNamespace.default(),
      mission_id,
      realized_contact_id,
      target_time
    )
  end

  @spec advance_realized_contact_time(ProcessNamespace.t(), binary(), binary(), DateTime.t()) ::
          :ok | {:error, term()}
  def advance_realized_contact_time(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id,
        %DateTime{} = target_time
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    with {:ok, _mission_runtime} <- ensure_mission_started(process_namespace, mission_id),
         {:ok, realized_contact_runtime} <-
           realized_contact_coordinator(process_namespace, mission_id, realized_contact_id) do
      ContactCoordinator.advance_time(realized_contact_runtime, target_time)
    end
  end

  @doc "What the running contact hasn't stored yet: `%{journals, persistence_errors}` (#71)."
  @spec contact_backlog(binary(), binary()) :: map()
  def contact_backlog(mission_id, realized_contact_id),
    do: ContactApi.backlog(mission_id, realized_contact_id)

  @doc "What the contact's journal consumers gave up at the end (`ContactBacklog.incomplete_at_end/3`)."
  @spec contact_incomplete_at_end(binary(), binary()) :: [map()]
  def contact_incomplete_at_end(mission_id, realized_contact_id),
    do: ContactApi.incomplete_at_end(mission_id, realized_contact_id)

  @doc "The contact's frame-SCID cross-check tallies (`ContactBacklog.scid_checks/3`, #102)."
  @spec contact_scid_checks(binary(), binary()) :: [map()]
  def contact_scid_checks(mission_id, realized_contact_id),
    do: ContactApi.scid_checks(mission_id, realized_contact_id)

  @doc """
  The mission's shared-listener adapters and Own listeners that refused a second connection,
  cluster-wide (see `Cadence.MissionRuntime.Engine.ContactApi`). Starts nothing.
  """
  @spec listener_refusals(binary()) :: [map()]
  def listener_refusals(mission_id), do: ContactApi.listener_refusals(mission_id)

  @doc "`listener_refusals/1` for one contact (its settler reads it at LOS)."
  @spec listener_refusals(binary(), binary()) :: [map()]
  def listener_refusals(mission_id, realized_contact_id),
    do: ContactApi.listener_refusals(mission_id, realized_contact_id)

  @spec realized_contact_running?(binary(), binary()) :: boolean()
  def realized_contact_running?(mission_id, realized_contact_id)
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    realized_contact_running?(ProcessNamespace.default(), mission_id, realized_contact_id)
  end

  @spec realized_contact_running?(ProcessNamespace.t(), binary(), binary()) :: boolean()
  def realized_contact_running?(
        %ProcessNamespace{} = process_namespace,
        mission_id,
        realized_contact_id
      )
      when is_binary(mission_id) and is_binary(realized_contact_id) do
    match?(
      {:ok, _realized_contact_runtime},
      realized_contact_runtime(process_namespace, mission_id, realized_contact_id)
    )
  end

  # Reads find what is running and never start it (#1291).
  defp running_mission(process_namespace, mission_id) do
    case runtime_pid(process_namespace, mission_id) do
      nil -> {:error, :mission_runtime_not_running}
      mission_runtime -> {:ok, mission_runtime}
    end
  end

  defp running_contact_coordinator(process_namespace, mission_id, realized_contact_id) do
    with {:ok, _mission_runtime} <- running_mission(process_namespace, mission_id) do
      realized_contact_coordinator(process_namespace, mission_id, realized_contact_id)
    end
  end

  defp runtime_pid(process_namespace, mission_id) do
    case Cluster.lookup(process_namespace, {:mission_runtime, mission_id}) do
      [{mission_runtime, _value}] when is_pid(mission_runtime) ->
        if node(mission_runtime) != node() or Process.alive?(mission_runtime),
          do: mission_runtime,
          else: nil

      [] ->
        nil
    end
  end

  defp stop_mission_runtime(process_namespace, mission_id, mission_runtime) do
    stop_registered_child(
      {process_namespace.mission_supervisor, node(mission_runtime)},
      mission_runtime,
      fn ->
        Cluster.lookup(process_namespace, {:mission_runtime, mission_id}) != []
      end,
      :mission_runtime_stop_timeout
    )
  end

  defp realized_contact_runtime(process_namespace, mission_id, realized_contact_id) do
    case Cluster.lookup(
           process_namespace,
           {:realized_contact_runtime, mission_id, realized_contact_id}
         ) do
      [{realized_contact_runtime, _value}] -> {:ok, realized_contact_runtime}
      [] -> {:error, :realized_contact_runtime_not_running}
    end
  end

  defp stop_realized_contact_runtime(
         process_namespace,
         mission_id,
         realized_contact_id,
         realized_contact_runtime
       ) do
    with :ok <-
           quiesce_realized_contact_runtime(process_namespace, mission_id, realized_contact_id) do
      stop_registered_child(
        MissionRuntime.realized_contact_supervisor_name(process_namespace, mission_id),
        realized_contact_runtime,
        fn ->
          match?(
            {:ok, _pid},
            realized_contact_runtime(process_namespace, mission_id, realized_contact_id)
          )
        end,
        :realized_contact_stop_timeout
      )
    end
  end

  defp quiesce_realized_contacts(process_namespace, mission_id) do
    mission_id
    |> realized_contact_coordinators(process_namespace)
    |> Enum.reduce_while(:ok, fn {_realized_contact_id, coordinator}, :ok ->
      case ContactCoordinator.quiesce(coordinator) do
        {:ok, _settlement} -> {:cont, :ok}
        {:error, :noproc} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp quiesce_realized_contact_runtime(process_namespace, mission_id, realized_contact_id) do
    case realized_contact_coordinator(process_namespace, mission_id, realized_contact_id) do
      {:ok, coordinator} ->
        case ContactCoordinator.quiesce(coordinator) do
          {:ok, _settlement} -> :ok
          {:error, :noproc} -> :ok
          {:error, reason} -> {:error, reason}
        end

      {:error, :realized_contact_runtime_not_running} ->
        :ok
    end
  end

  defp realized_contact_coordinators(mission_id, process_namespace) do
    process_namespace
    |> Cluster.select([
      {{{:realized_contact_coordinator, mission_id, :"$1"}, :"$2", :_}, [], [{{:"$1", :"$2"}}]}
    ])
    |> Enum.filter(fn {_realized_contact_id, coordinator} ->
      node(coordinator) != node() or Process.alive?(coordinator)
    end)
  rescue
    ArgumentError -> []
  catch
    :exit, _reason -> []
  end

  defp terminate_unregistered_mission_runtimes(process_namespace) do
    case Process.whereis(process_namespace.mission_supervisor) do
      nil ->
        :ok

      mission_supervisor ->
        mission_supervisor
        |> safe_which_children()
        |> Enum.each(fn
          {_child_id, mission_runtime, :supervisor, _modules} when is_pid(mission_runtime) ->
            safe_terminate_child(mission_supervisor, mission_runtime)

          _other_child ->
            :ok
        end)
    end
  end

  defp stop_registered_child(supervisor, runtime, registered?, timeout_reason) do
    monitor_ref = Process.monitor(runtime)
    result = DynamicSupervisor.terminate_child(supervisor, runtime)

    case result do
      :ok ->
        with :ok <- await_runtime_down(monitor_ref, timeout_reason) do
          await_runtime_unregistered(registered?, 500, timeout_reason)
        end

      # Already exited (e.g. a contact settler stopped it first, DECISIONS #71): the caller's
      # goal holds once it's unregistered.
      {:error, :not_found} ->
        Process.demonitor(monitor_ref, [:flush])
        await_runtime_unregistered(registered?, 500, timeout_reason)

      {:error, _reason} = error ->
        Process.demonitor(monitor_ref, [:flush])
        error
    end
  end

  defp await_runtime_down(monitor_ref, timeout_reason) do
    receive do
      {:DOWN, ^monitor_ref, :process, _pid, _reason} -> :ok
    after
      5_000 ->
        Process.demonitor(monitor_ref, [:flush])
        {:error, timeout_reason}
    end
  end

  defp await_runtime_unregistered(_registered?, 0, timeout_reason) do
    {:error, timeout_reason}
  end

  defp await_runtime_unregistered(registered?, attempts_left, timeout_reason) do
    if registered?.() do
      Process.sleep(10)
      await_runtime_unregistered(registered?, attempts_left - 1, timeout_reason)
    else
      :ok
    end
  end

  defp realized_contact_coordinator(process_namespace, mission_id, realized_contact_id) do
    case Cluster.lookup(
           process_namespace,
           {:realized_contact_coordinator, mission_id, realized_contact_id}
         ) do
      [{realized_contact_runtime, _value}] -> {:ok, realized_contact_runtime}
      [] -> {:error, :realized_contact_runtime_not_running}
    end
  end

  defp safe_which_children(mission_supervisor) do
    DynamicSupervisor.which_children(mission_supervisor)
  catch
    :exit, _reason -> []
  end

  defp safe_terminate_child(mission_supervisor, mission_runtime) do
    DynamicSupervisor.terminate_child(mission_supervisor, mission_runtime)
  catch
    :exit, _reason -> :ok
  end
end
