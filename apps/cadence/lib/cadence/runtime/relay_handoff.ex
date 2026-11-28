defmodule Cadence.Runtime.RelayHandoff do
  @moduledoc """
  Hands the packets a relay endpoint carried for other crafts to those crafts' own partitions
  (#1078 P5 slice E1b-2).

  The relay's partition decodes and reassembles its evidence (its stream, its journal positions)
  and returns, in `relayed_packet_records`, each origin craft's packets with that craft's managed
  source endpoint as their source. A partition applies one basis (its craft's revision, plans and
  rules), so those packets are processed by the origin craft's partition: this module, run from the
  ingress caller's process (never from inside a partition, so no partition waits on another), calls
  each origin partition once per evidence and attaches the results as `relayed_results`, one per
  origin craft, each a complete processing result of that craft's partition.

  A hand-off that fails fails the evidence: the journal does not acknowledge it and retries. The
  retry is safe: the relay partition answers the same evidence from its retained result, and an
  origin partition answers the same packets from its own, so nothing is applied twice.
  """

  alias Cadence.Ingress.RawEvidence
  alias Cadence.Runtime.MissionCoordinator
  alias Cadence.Runtime.ProcessNamespace

  @doc "Adds `relayed_results` to the relay's processing result, or returns it as it was."
  @spec run(ProcessNamespace.t(), RawEvidence.t(), map()) :: {:ok, map()} | {:error, term()}
  def run(%ProcessNamespace{} = namespace, %RawEvidence{} = raw_evidence, %{} = result) do
    case Map.get(result, :relayed_packet_records, []) do
      [] ->
        {:ok, result}

      packets ->
        packets
        |> Enum.group_by(& &1.source_endpoint_ref)
        |> Enum.sort_by(fn {endpoint, _packets} -> endpoint end)
        |> hand_off(namespace, raw_evidence, result)
    end
  end

  defp hand_off(groups, namespace, raw_evidence, result) do
    Enum.reduce_while(groups, {:ok, []}, fn {endpoint, packets}, {:ok, results} ->
      request = %{
        raw_evidence: raw_evidence,
        packet_records: packets,
        resume_offset: Map.get(result, :resume_offset),
        applied_through: Map.get(result, :applied_through)
      }

      case MissionCoordinator.process_relayed_packets(
             namespace,
             raw_evidence.mission_id,
             endpoint,
             request
           ) do
        {:ok, relayed} ->
          emit(raw_evidence, endpoint, packets)
          {:cont, {:ok, [relayed | results]}}

        {:error, reason} ->
          {:halt, {:error, {:relay_handoff_failed, endpoint, reason}}}
      end
    end)
    |> case do
      {:ok, results} -> {:ok, Map.put(result, :relayed_results, Enum.reverse(results))}
      {:error, reason} -> {:error, reason}
    end
  end

  defp emit(raw_evidence, endpoint, packets) do
    :telemetry.execute(
      [:cadence, :protocol, :relay, :handed_off],
      %{packets: length(packets)},
      %{
        mission_id: raw_evidence.mission_id,
        source_endpoint_id: raw_evidence.source_endpoint_ref,
        origin_endpoint_id: endpoint
      }
    )
  end
end
