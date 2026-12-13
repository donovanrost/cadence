defmodule Cadence.Data.Runtime.Supervisor do
  @moduledoc false

  use Supervisor

  alias Cadence.Data.IngressArchive
  alias Cadence.Data.Protocol.RecordArchive
  alias Cadence.Platform.Missions
  alias Cadence.RootComposition

  alias Cadence.Data.ProcessNamespace
  alias Cadence.Data.Runtime.Contracts.SessionQualification
  alias Cadence.Data.Runtime.{ProfileAcceptor, SessionReadiness}

  alias Cadence.Data.Telemetry.{CurrentValueStore, HistoryStore, Storage}

  def child_spec(opts) do
    composition = root_composition(opts)
    process_namespace = process_namespace(opts, composition)

    %{
      id: process_namespace.root_supervisor,
      start: {__MODULE__, :start_link, [Keyword.put(opts, :root_composition, composition)]},
      type: :supervisor
    }
  end

  def start_link(opts \\ []) do
    composition = root_composition(opts)
    opts = Keyword.put(opts, :root_composition, composition)
    process_namespace = process_namespace(opts, composition)
    Supervisor.start_link(__MODULE__, opts, name: process_namespace.root_supervisor)
  end

  @impl true
  def init(opts) do
    composition = root_composition(opts)
    policies = persistence_policies(opts, composition)
    process_namespace = process_namespace(opts, composition)

    cluster = composition.runtime_cluster || nil

    if cluster do
      id = Keyword.fetch!(cluster, :id)
      scope = Keyword.fetch!(cluster, :scope)

      unless is_atom(id) or is_binary(id),
        do: raise(ArgumentError, "runtime cluster id must be an atom or string")

      unless is_atom(scope) and not is_nil(scope),
        do: raise(ArgumentError, "runtime cluster scope must be a named atom")

      unless Node.alive?(),
        do: raise(ArgumentError, "runtime clustering requires a named BEAM node")
    end

    children =
      resource_children(opts, policies, composition) ++
        [
          {Cadence.Data.Runtime.CapabilityRegistry, name: process_namespace.capability_registry},
          {Registry, keys: :unique, name: process_namespace.registry, meta: [cluster: cluster]},
          {Cadence.Data.Runtime.PacketDefinitionCache, process_namespace: process_namespace},
          # #451 T1: the decoded monitoring and algorithm plans, once per plan per node.
          {Cadence.Data.Runtime.MonitoringPlanCache, process_namespace: process_namespace},
          # #1190: which origin partitions a relay's hand-off has given up on, for a cooldown.
          {Cadence.Data.Runtime.RelayHandoff.Breaker, process_namespace: process_namespace},
          # #83: watches the contacts' ingest buffers and dropped frames for the attention read.
          {Cadence.Data.Runtime.IngressBackpressureMonitor,
           process_namespace: process_namespace,
           organization_for: &Missions.organization_id_for_mission/1},
          {SessionReadiness,
           name: SessionReadiness.name(process_namespace), policy: session_policy(composition)},
          # (A): one listener per listen-mode provider profile, handing peers to their contacts.
          {DynamicSupervisor,
           strategy: :one_for_one, name: ProfileAcceptor.supervisor_name(process_namespace)},
          {DynamicSupervisor,
           strategy: :one_for_one,
           name: process_namespace.mission_supervisor,
           extra_arguments: [runtime_child_opts(opts, policies, process_namespace, composition)]}
        ]

    cluster_children =
      if cluster do
        [
          {Cadence.Data.Runtime.ClusterSupervisor,
           process_namespace: process_namespace,
           runtime_opts: runtime_child_opts(opts, policies, process_namespace, composition)}
        ]
      else
        []
      end

    Supervisor.init(children ++ cluster_children, strategy: :one_for_all)
  end

  defp session_policy(composition), do: composition.uplink_session_policy || SessionQualification

  defp resource_children(opts, policies, composition) do
    case Keyword.fetch(opts, :resource_children) do
      {:ok, children} when is_list(children) ->
        children

      :error ->
        profiler_children(opts, policies, composition) ++
          runtime_health_children(composition) ++
          telemetry_fact_consumer_children(composition) ++
          ingress_archive_children(policies) ++
          protocol_record_archive_children(policies) ++
          telemetry_backend_children(policies)
    end
  end

  defp profiler_children(_opts, _policies, %RootComposition{profiler: :disabled}), do: []

  defp profiler_children(opts, policies, %RootComposition{} = composition) do
    [{Cadence.Data.Telemetry.Profiler, profiler_child_opts(opts, policies, composition)}]
  end

  # The in-memory health view of the runtime's schedulers and dispatchers: a data process.
  defp runtime_health_children(%RootComposition{} = composition),
    do: [{Cadence.Data.Telemetry.RuntimeHealth, composition.runtime_health_child_opts}]

  # Keeps the latest-value projection in step with the observation identity selections (Z1r).
  defp telemetry_fact_consumer_children(%RootComposition{} = composition),
    do: [{Cadence.Data.Telemetry.FactConsumer, composition.telemetry_fact_consumer_opts}]

  defp telemetry_backend_children(policies) do
    [
      CurrentValueStore.child_spec(policies.current_value_store),
      HistoryStore.child_spec(policies.history_store),
      Storage.child_spec(policies.telemetry_storage)
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp ingress_archive_children(policies) do
    [IngressArchive.child_spec(policies.ingress_archive)]
    |> Enum.reject(&is_nil/1)
  end

  defp protocol_record_archive_children(policies) do
    [RecordArchive.child_spec(policies.record_archive)]
    |> Enum.reject(&is_nil/1)
  end

  defp persistence_policies(_opts, %RootComposition{} = composition) do
    %{
      current_value_store: composition.current_value_store_policy,
      telemetry_storage: composition.telemetry_storage_policy,
      history_store: composition.history_store_policy,
      ingress_archive: composition.ingress_archive_policy,
      record_archive: composition.record_archive_policy,
      runtime_persistence: composition.runtime_persistence_policy,
      ingress_archive_consumer: composition.ingress_archive_consumer_policy
    }
  end

  defp profiler_child_opts(_opts, policies, %RootComposition{} = composition) do
    composition.profiler_child_opts
    |> Keyword.put(:ingress_archive_policy, policies.ingress_archive)
    |> Keyword.put(:record_archive_policy, policies.record_archive)
  end

  defp runtime_child_opts(
         opts,
         policies,
         process_namespace,
         %RootComposition{} = composition
       ) do
    opts
    |> Keyword.get(:mission_runtime_opts, [])
    |> Keyword.put(:process_namespace, process_namespace)
    |> Keyword.put(:persistence_policy, policies.runtime_persistence)
    |> Keyword.put(:current_value_store_policy, policies.current_value_store)
    |> Keyword.put(:telemetry_storage_policy, policies.telemetry_storage)
    |> Keyword.put(:ingress_journal_policy, composition.ingress_journal_policy)
    |> Keyword.put(:ingress_archive_consumer_policy, policies.ingress_archive_consumer)
    |> Keyword.put(:profiler, composition.profiler)
  end

  defp process_namespace(_opts, %RootComposition{} = composition),
    do: composition.runtime_process_namespace

  defp root_composition(opts) do
    case Keyword.fetch(opts, :root_composition) do
      {:ok, %RootComposition{} = composition} ->
        composition

      :error ->
        mission_runtime_opts = Keyword.get(opts, :mission_runtime_opts, [])

        compatibility_opts =
          []
          |> Keyword.put(
            :runtime_process_namespace,
            Keyword.get_lazy(opts, :process_namespace, &ProcessNamespace.default/0)
          )
          |> copy_ingress_journal_policy(opts, mission_runtime_opts)
          |> copy_profiler(opts, mission_runtime_opts)
          |> copy_option(opts, :cluster, :runtime_cluster)
          |> copy_option(opts, :uplink_session_policy)
          |> copy_option(opts, :profiler_child_opts)
          |> copy_option(opts, :runtime_health_child_opts)
          |> copy_option(opts, :current_value_store_policy)
          |> copy_option(opts, :telemetry_storage_policy)
          |> copy_option(opts, :history_store_policy)
          |> copy_option(opts, :ingress_archive_policy)
          |> copy_option(opts, :record_archive_policy)
          |> copy_option(opts, :persistence_policy, :runtime_persistence_policy)
          |> copy_option(opts, :ingress_archive_consumer_policy)

        RootComposition.from_application(compatibility_opts)
    end
  end

  defp copy_option(target, source, source_key, target_key \\ nil) do
    case Keyword.fetch(source, source_key) do
      {:ok, value} -> Keyword.put(target, target_key || source_key, value)
      :error -> target
    end
  end

  defp copy_ingress_journal_policy(target, opts, mission_runtime_opts) do
    case Keyword.fetch(opts, :ingress_journal_policy) do
      {:ok, policy} ->
        Keyword.put(target, :ingress_journal_policy, policy)

      :error ->
        copy_option(target, mission_runtime_opts, :ingress_journal_policy)
    end
  end

  defp copy_profiler(target, opts, mission_runtime_opts) do
    case Keyword.fetch(opts, :profiler) do
      {:ok, profiler} -> Keyword.put(target, :profiler, profiler)
      :error -> copy_option(target, mission_runtime_opts, :profiler)
    end
  end
end
