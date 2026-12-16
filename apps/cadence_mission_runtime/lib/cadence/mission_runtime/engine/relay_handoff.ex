defmodule Cadence.MissionRuntime.Engine.RelayHandoff do
  @moduledoc """
  Hands the packets a relay endpoint carried for other crafts to those crafts' own partitions
  (#1078 P5 slice E1b-2), and bounds what a partition that can't take them costs the relay's
  stream (#1190).

  The relay's partition decodes and reassembles its evidence (its stream, its journal positions)
  and returns, in `relayed_packet_records`, each origin craft's packets with that craft's managed
  source endpoint as their source. A partition applies one basis (its craft's revision, plans and
  rules), so those packets are processed by the origin craft's partition: this module, run from the
  ingress caller's process (never from inside a partition, so no partition waits on another), calls
  each origin partition once per evidence and attaches the results as `relayed_results`, one per
  origin craft, each a complete processing result of that craft's partition.

  **A partition that can't take them.** Each attempt has its own timeout and its deadline travels
  with the request (a partition that was busy or blocked answers `:relay_handoff_expired` instead
  of applying a request nobody waits for). A failed attempt is retried with backoff inside a
  window (`config :cadence_mission_runtime, :relay_handoff`, 5 minutes by default). When the window ends, that
  origin craft's packets in the evidence are **refused**: a `relay_origin_unavailable` protocol
  anomaly (counted by `[:cadence, :protocol, :relay, :refused]`, in the anomaly feed) and the rest
  of the evidence (the relay's own packets, the other crafts') proceeds and is acknowledged. The
  refused packets stay in the raw evidence in the ingress archive, so they can be replayed once
  the partition is healthy. A refusal opens a `Breaker` for the endpoint (the standard three states):
  while it is open the evidences that follow refuse that craft's packets **with no attempt**, so a
  hung origin costs the stream nothing per evidence; after the cooldown exactly one evidence probes
  with one attempt (the others refuse while it is in flight); success closes it, failure opens it
  again.

  A retry of an evidence the journal did not acknowledge is safe: the relay partition answers the
  same evidence from its retained result, and an origin partition answers the same packets from
  its own, so nothing is applied twice.
  """

  require Logger

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Engine.MissionCoordinator
  alias Cadence.MissionRuntime.Engine.RelayHandoff.Breaker
  alias Cadence.MissionRuntime.ProcessNamespace
  alias Cadence.MissionRuntime.Protocol.Contracts.ProtocolAnomaly
  alias Cadence.Platform.ContentHash

  @defaults [
    attempt_timeout_ms: 5_000,
    window_ms: 300_000,
    backoff_initial_ms: 500,
    backoff_max_ms: 15_000,
    cooldown_ms: 60_000
  ]

  @doc "Adds `relayed_results` to the relay's processing result, or returns it as it was."
  @spec run(ProcessNamespace.t(), RawEvidence.t(), map()) :: {:ok, map()}
  def run(%ProcessNamespace{} = namespace, %RawEvidence{} = raw_evidence, %{} = result) do
    case Map.get(result, :relayed_packet_records, []) do
      [] ->
        {:ok, result}

      packets ->
        settings =
          Keyword.merge(
            @defaults,
            Application.get_env(:cadence_mission_runtime, :relay_handoff, [])
          )

        outcomes =
          packets
          |> Enum.group_by(& &1.source_endpoint_ref)
          |> Enum.sort_by(fn {endpoint, _packets} -> endpoint end)
          |> Enum.map(fn {endpoint, group} ->
            {endpoint, group, deliver(namespace, raw_evidence, result, endpoint, group, settings)}
          end)

        {:ok, apply_outcomes(result, raw_evidence, outcomes, settings)}
    end
  end

  @doc false
  # What a relay's partition hands an origin craft's: the packets with where its stream is.
  @spec request(RawEvidence.t(), map(), [struct()]) :: map()
  def request(%RawEvidence{} = raw_evidence, result, packets) do
    %{
      raw_evidence: raw_evidence,
      packet_records: packets,
      resume_offset: Map.get(result, :resume_offset),
      applied_through: Map.get(result, :applied_through)
    }
  end

  @doc false
  @spec emit_handed_off(RawEvidence.t(), binary(), [struct()]) :: :ok
  def emit_handed_off(raw_evidence, endpoint, packets),
    do: do_emit_handed_off(raw_evidence, endpoint, packets)

  @doc """
  The anomaly for packets of an origin craft that can't be handed anywhere because its managed
  endpoint is not a source of the runtime they were decoded for (`relay_origin_unroutable`).
  """
  @spec unroutable_anomaly(RawEvidence.t(), binary(), [struct()]) :: ProtocolAnomaly.t()
  def unroutable_anomaly(%RawEvidence{} = raw_evidence, endpoint, [first | _] = packets) do
    craft = first.spacecraft_id

    ProtocolAnomaly.new(%{
      anomaly_id:
        "protocol_anomaly_" <>
          ContentHash.term_sha256({:relay_origin_unroutable, raw_evidence.evidence_id, craft}),
      evidence_id: raw_evidence.evidence_id,
      mission_id: raw_evidence.mission_id,
      source_endpoint_ref: raw_evidence.source_endpoint_ref,
      spacecraft_id: craft,
      protocol_family: raw_evidence.protocol_family,
      direction: raw_evidence.direction,
      anomaly_kind: :relay_origin_unroutable,
      scid: get_in(first.provenance, [:tm, :scid]),
      recorded_at: DateTime.utc_now(),
      metadata: %{
        origin_spacecraft_id: craft,
        origin_endpoint_id: endpoint,
        packets: length(packets)
      }
    })
  end

  # --- one origin's packets ---------------------------------------------------------------------

  defp deliver(namespace, raw_evidence, result, endpoint, packets, settings) do
    mission = raw_evidence.mission_id
    started = now_ms()

    request = fn ->
      raw_evidence
      |> request(result, packets)
      |> Map.put(:deadline_ms, System.os_time(:millisecond) + settings[:attempt_timeout_ms])
    end

    lease = settings[:attempt_timeout_ms] + 1_000

    case Breaker.acquire(namespace, mission, endpoint, started, lease) do
      # Open, or a probe is already in flight: no attempt at all.
      :refuse ->
        {:unavailable,
         %{attempts: 0, elapsed_ms: 0, reason: "circuit_open", cause: "circuit_open"}}

      # Half-open: this evidence is the one probe, with one attempt.
      :probe ->
        run_attempts(namespace, mission, endpoint, request, settings, started, 0)

      :proceed ->
        run_attempts(
          namespace,
          mission,
          endpoint,
          request,
          settings,
          started,
          settings[:window_ms]
        )
    end
  end

  defp run_attempts(namespace, mission, endpoint, request, settings, started, window) do
    attempt_state = %{
      namespace: namespace,
      mission: mission,
      endpoint: endpoint,
      request: request,
      settings: settings,
      started: started,
      window: window
    }

    case attempt(attempt_state, 1, nil) do
      {:ok, relayed} ->
        Breaker.success(namespace, mission, endpoint)
        {:ok, relayed}

      {:unavailable, info} ->
        Breaker.failure(namespace, mission, endpoint, now_ms(), settings[:cooldown_ms])
        {:unavailable, info}
    end
  end

  defp attempt(state, n, backoff) do
    %{namespace: namespace, mission: mission, endpoint: endpoint, settings: settings} = state

    outcome =
      MissionCoordinator.process_relayed_packets(
        namespace,
        mission,
        endpoint,
        state.request.(),
        settings[:attempt_timeout_ms]
      )

    emit_attempt(mission, endpoint, n, outcome)

    case outcome do
      {:ok, relayed} ->
        {:ok, relayed}

      {:error, reason} ->
        backoff = next_backoff(backoff, settings)
        elapsed = now_ms() - state.started

        if elapsed + backoff + settings[:attempt_timeout_ms] > state.window do
          {:unavailable,
           %{attempts: n, elapsed_ms: elapsed, reason: inspect(reason), cause: cause(reason)}}
        else
          warn_first_failure(n, endpoint, mission, reason, state.window)
          Process.sleep(backoff)
          attempt(state, n + 1, backoff)
        end
    end
  end

  # What identical failures share, whatever their detail (a pid, a timeout): the reason's name.
  defp cause(reason) when is_atom(reason), do: Atom.to_string(reason)

  defp cause(reason)
       when is_tuple(reason) and tuple_size(reason) > 0 and is_atom(elem(reason, 0)),
       do: Atom.to_string(elem(reason, 0))

  defp cause(_reason), do: "unknown"

  defp warn_first_failure(1, endpoint, mission, reason, window) do
    Logger.warning(
      "relay hand-off to #{endpoint} failed (#{inspect(reason)}); retrying for up to #{window} ms",
      mission_id: mission
    )
  end

  defp warn_first_failure(_attempt, _endpoint, _mission, _reason, _window), do: :ok

  # One event per call to an origin partition: the number of attempts a hung origin costs.
  defp emit_attempt(mission, endpoint, n, outcome) do
    :telemetry.execute(
      [:cadence, :protocol, :relay, :attempt],
      %{count: 1},
      %{
        mission_id: mission,
        origin_endpoint_id: endpoint,
        attempt: n,
        outcome: if(match?({:ok, _}, outcome), do: :ok, else: :error)
      }
    )
  end

  defp next_backoff(nil, settings), do: settings[:backoff_initial_ms]
  defp next_backoff(previous, settings), do: min(previous * 2, settings[:backoff_max_ms])

  # --- the outcome ------------------------------------------------------------------------------

  defp apply_outcomes(result, raw_evidence, outcomes, settings) do
    handed = for {_endpoint, _packets, {:ok, relayed}} <- outcomes, do: relayed

    refused =
      for {endpoint, packets, {:unavailable, info}} <- outcomes, do: {endpoint, packets, info}

    for {endpoint, packets, {:ok, _relayed}} <- outcomes,
        do: do_emit_handed_off(raw_evidence, endpoint, packets)

    result
    |> Map.put(:relayed_results, handed)
    |> refuse(raw_evidence, refused, settings)
  end

  defp refuse(result, _raw_evidence, [], _settings), do: result

  defp refuse(result, raw_evidence, refused, settings) do
    anomalies =
      for {endpoint, packets, info} <- refused do
        emit_refused(raw_evidence, endpoint, packets, info)
        anomaly(raw_evidence, endpoint, packets, info, settings)
      end

    refused_packets =
      for {endpoint, packets, _info} <- refused,
          packet <- packets,
          do: {packet.packet_id, endpoint}

    result
    |> Map.update(:protocol_anomalies, anomalies, &(&1 ++ anomalies))
    |> Map.update(:relayed_packet_records, [], fn packets ->
      Enum.reject(packets, &({&1.packet_id, &1.source_endpoint_ref} in refused_packets))
    end)
  end

  # Deterministic, so a retry of the same evidence writes the same row.
  defp anomaly(raw_evidence, endpoint, [first | _] = packets, info, settings) do
    craft = first.spacecraft_id

    ProtocolAnomaly.new(%{
      anomaly_id:
        "protocol_anomaly_" <>
          ContentHash.term_sha256({:relay_origin_unavailable, raw_evidence.evidence_id, craft}),
      evidence_id: raw_evidence.evidence_id,
      mission_id: raw_evidence.mission_id,
      source_endpoint_ref: raw_evidence.source_endpoint_ref,
      spacecraft_id: craft,
      protocol_family: raw_evidence.protocol_family,
      direction: raw_evidence.direction,
      anomaly_kind: :relay_origin_unavailable,
      scid: get_in(first.provenance, [:tm, :scid]),
      recorded_at: DateTime.utc_now(),
      metadata: %{
        origin_spacecraft_id: craft,
        origin_endpoint_id: endpoint,
        packets: length(packets),
        attempts: info.attempts,
        waited_ms: info.elapsed_ms,
        window_ms: settings[:window_ms],
        reason: info.reason,
        cause: info.cause
      }
    })
  end

  defp do_emit_handed_off(raw_evidence, endpoint, packets) do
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

  defp emit_refused(raw_evidence, endpoint, packets, info) do
    Logger.warning(
      "relay hand-off to #{endpoint} refused #{length(packets)} packet(s) after #{info.attempts} attempt(s): #{info.reason}",
      mission_id: raw_evidence.mission_id
    )

    :telemetry.execute(
      [:cadence, :protocol, :relay, :refused],
      %{packets: length(packets), attempts: info.attempts},
      %{
        mission_id: raw_evidence.mission_id,
        source_endpoint_id: raw_evidence.source_endpoint_ref,
        origin_endpoint_id: endpoint,
        reason: :relay_origin_unavailable
      }
    )
  end

  defp now_ms, do: System.monotonic_time(:millisecond)
end
