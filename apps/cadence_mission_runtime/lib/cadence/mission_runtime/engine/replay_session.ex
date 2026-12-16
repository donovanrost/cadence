defmodule Cadence.MissionRuntime.Engine.ReplaySession do
  @moduledoc """
  Public data-plane boundary for isolated deterministic replay execution.

  A replay session owns unregistered partition processes, and the packet-definition cache they
  share, for the duration of a bounded evidence set, drains their runtime records, and stops every
  process before returning. Callers never depend on partition identity or process
  implementation details.
  """

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Flight.Ingress.RawEvidence

  alias Cadence.MissionRuntime.Engine.Contracts.{MissionRuntimeSpec, SourceRuntimeBases}
  alias Cadence.MissionRuntime.Engine.Contracts.PartitionKey
  alias Cadence.MissionRuntime.Engine.{PacketDefinitionCache, PartitionOwner, RelayHandoff}

  @type runtime_records :: %{
          capability_records: [term()],
          action_requests: [term()],
          timer_events: [term()]
        }

  @doc """
  Processes `raw_evidences` under `spec`. `opts[:scid_routes]` is the `ScidRoutesBasis` the
  partitions check frames against (none: nothing is checked).
  """
  @spec process([RawEvidence.t()], MissionRuntimeSpec.t(), keyword()) ::
          {:ok, %{processing_results: [map()], runtime_records: runtime_records()}}
          | {:error, term()}
  def process(
        raw_evidences,
        %MissionRuntimeSpec{binding_set: %BindingSet{} = binding_set} = spec,
        opts \\ []
      )
      when is_list(raw_evidences) do
    scid_routes = Keyword.get(opts, :scid_routes)

    # The session hosts its own partition owners, outside any `Runtime.Supervisor`, so it also
    # hosts the cache they decode their packet definitions into, and holds the routes they check
    # frames against (no mission admission holds them here).
    {:ok, cache} = PacketDefinitionCache.start_link()
    host = %{cache: cache, scid_routes: scid_routes}

    try do
      case process_all(raw_evidences, spec, binding_set, host, %{}, []) do
        {:ok, processing_results, partition_owners} ->
          finalize(processing_results, partition_owners)

        {:error, reason, partition_owners} ->
          stop_partition_owners(partition_owners)
          {:error, reason}
      end
    after
      GenServer.stop(cache)
    end
  end

  defp process_all([], _spec, _binding_set, _cache, partition_owners, acc) do
    {:ok, acc, partition_owners}
  end

  defp process_all(
         [%RawEvidence{} = raw_evidence | remaining],
         spec,
         binding_set,
         host,
         partition_owners,
         acc
       ) do
    partition_key = PartitionKey.from_raw_evidence(raw_evidence)

    case ensure_partition_owner(
           partition_owners,
           partition_key,
           spec,
           binding_set,
           host,
           raw_evidence
         ) do
      {:ok, partition_owner, next_partition_owners} ->
        process_one(
          raw_evidence,
          partition_owner,
          {spec, binding_set, host},
          next_partition_owners,
          remaining,
          acc
        )

      {:error, reason} ->
        {:error, {raw_evidence.evidence_id, reason}, partition_owners}
    end
  end

  defp process_one(raw_evidence, partition_owner, runtime, partition_owners, remaining, acc) do
    {spec, binding_set, host} = runtime

    with {:ok, result} <- PartitionOwner.process_raw_evidence(partition_owner, raw_evidence),
         {:ok, result, relayed, owners} <-
           hand_off_relayed(raw_evidence, result, runtime, partition_owners) do
      process_all(
        remaining,
        spec,
        binding_set,
        host,
        owners,
        Enum.reverse(relayed) ++ [result | acc]
      )
    else
      {:error, reason} -> {:error, {raw_evidence.evidence_id, reason}, partition_owners}
      {:error, reason, owners} -> {:error, {raw_evidence.evidence_id, reason}, owners}
    end
  end

  # A relay's packets for another craft are handed to that craft's partition, as live does (#1078
  # E1b-2, #1188): the session hosts it like any other, with the replay clock, and its result is a
  # result of its own, after the relay's in the session's results. An origin whose managed
  # endpoint is not a source of the replayed runtime is refused (`relay_origin_unroutable`).
  defp hand_off_relayed(raw_evidence, result, runtime, partition_owners) do
    case Map.get(result, :relayed_packet_records, []) do
      [] ->
        {:ok, result, [], partition_owners}

      packets ->
        packets
        |> Enum.group_by(& &1.source_endpoint_ref)
        |> Enum.sort_by(fn {endpoint, _packets} -> endpoint end)
        |> Enum.reduce_while({:ok, result, [], partition_owners}, fn {endpoint, group}, acc ->
          step_relayed(acc, raw_evidence, endpoint, group, runtime)
        end)
    end
  end

  defp step_relayed({:ok, result, handed, owners}, raw_evidence, endpoint, group, runtime) do
    {spec, binding_set, host} = runtime

    if source_of_runtime?(spec, endpoint) do
      key = PartitionKey.new(%{affinity: :source_endpoint, value: endpoint})

      with {:ok, owner, owners} <-
             ensure_partition_owner(owners, key, spec, binding_set, host, raw_evidence),
           {:ok, relayed} <-
             PartitionOwner.process_relayed_packets(
               owner,
               RelayHandoff.request(raw_evidence, result, group)
             ) do
        RelayHandoff.emit_handed_off(raw_evidence, endpoint, group)
        {:cont, {:ok, result, handed ++ [relayed], owners}}
      else
        {:error, reason} -> {:halt, {:error, reason, owners}}
      end
    else
      anomaly = RelayHandoff.unroutable_anomaly(raw_evidence, endpoint, group)
      result = Map.update(result, :protocol_anomalies, [anomaly], &(&1 ++ [anomaly]))
      {:cont, {:ok, result, handed, owners}}
    end
  end

  # A replay with per-source bases replays those sources; one without runs every endpoint on its
  # one basis.
  defp source_of_runtime?(%{source_runtime_bases: %SourceRuntimeBases{} = bases}, endpoint),
    do: match?({:ok, _basis}, SourceRuntimeBases.fetch(bases, endpoint))

  defp source_of_runtime?(_spec, _endpoint), do: true

  defp ensure_partition_owner(
         partition_owners,
         %PartitionKey{} = partition_key,
         spec,
         binding_set,
         host,
         raw_evidence
       ) do
    case Map.fetch(partition_owners, partition_key) do
      {:ok, partition_owner} ->
        {:ok, partition_owner, partition_owners}

      :error ->
        start_partition_owner(
          partition_owners,
          partition_key,
          spec,
          binding_set,
          host,
          raw_evidence
        )
    end
  end

  defp start_partition_owner(
         partition_owners,
         partition_key,
         spec,
         binding_set,
         host,
         raw_evidence
       ) do
    case PartitionOwner.start_link(
           mission_id: spec.mission_id,
           partition_key: partition_key,
           active_activation: spec,
           binding_set: binding_set,
           register?: false,
           packet_definition_cache: host.cache,
           scid_routes_basis: host.scid_routes,
           persist_runtime_records?: false,
           profiler: :disabled,
           clock_mode: :replay,
           initial_time: replay_time_for_raw_evidence(raw_evidence)
         ) do
      {:ok, partition_owner} ->
        {:ok, partition_owner, Map.put(partition_owners, partition_key, partition_owner)}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp finalize(processing_results, partition_owners) do
    result =
      with {:ok, runtime_records} <- drain_partition_owners(partition_owners) do
        {:ok,
         %{
           processing_results: Enum.reverse(processing_results),
           runtime_records: runtime_records
         }}
      end

    stop_partition_owners(partition_owners)
    result
  end

  defp drain_partition_owners(partition_owners) do
    Enum.reduce_while(partition_owners, {:ok, empty_runtime_records()}, fn
      {_partition_key, partition_owner}, {:ok, runtime_records} ->
        case PartitionOwner.drain_runtime_records(partition_owner) do
          {:ok, partition_runtime_records} ->
            {:cont, {:ok, merge_runtime_records(runtime_records, partition_runtime_records)}}

          {:error, reason} ->
            {:halt, {:error, reason}}
        end
    end)
  end

  defp stop_partition_owners(partition_owners) do
    Enum.each(partition_owners, fn
      {_partition_key, partition_owner} when is_pid(partition_owner) ->
        if Process.alive?(partition_owner), do: PartitionOwner.stop(partition_owner)
    end)
  end

  defp empty_runtime_records do
    %{capability_records: [], action_requests: [], timer_events: []}
  end

  defp merge_runtime_records(left, right) do
    %{
      capability_records: left.capability_records ++ right.capability_records,
      action_requests: left.action_requests ++ right.action_requests,
      timer_events: left.timer_events ++ right.timer_events
    }
  end

  defp replay_time_for_raw_evidence(raw_evidence) do
    raw_evidence.source_time || raw_evidence.receipt_time
  end
end
