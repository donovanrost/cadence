defmodule Cadence.MissionRuntime.Engine.Persistence do
  @moduledoc """
  Data-plane persistence boundary for runtime evidence and observations.
  """

  alias Ecto.Changeset
  alias Ecto.Multi

  alias Cadence.MissionRuntime.Engine.Contracts.{
    CombinedDownlinkRecord,
    DownlinkDiagnostic,
    DownlinkObservation
  }

  alias Cadence.Flight.Ingress.RawEvidence
  alias Cadence.MissionRuntime.Composition
  alias Cadence.MissionRuntime.Engine.Contracts.OperationalEvents, as: TransportEvents
  alias Cadence.MissionRuntime.IngressArchive
  alias Cadence.MissionRuntime.Protocol.RecordArchive
  alias Cadence.Platform.ContentHash
  alias Cadence.Platform.EventBus
  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.Event, as: OperationalEvent
  alias Cadence.Platform.OrganizationScope
  alias Cadence.Platform.Repo
  alias Cadence.Platform.ScopedReadUpdates
  alias Cadence.Semantics.Result

  alias Cadence.MissionRuntime.Engine.Contracts.{
    DownlinkRecordsPersisted,
    Facts,
    ManagedRecordsPersisted,
    MissionRuntimeSpec,
    ProcessingResultsPersisted,
    TransportRecordsPersisted
  }

  alias Cadence.MissionRuntime.Engine.{DownlinkRecords, ManagedRecords, TransportRecords}

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.MissionRuntime.Engine.Sinks

  @type policy :: %{
          required(:ingress_archive) => IngressArchive.policy(),
          required(:record_archive) => RecordArchive.policy(),
          required(:sinks) => Sinks.t(),
          required(:event_bus) => EventBus.server()
        }

  @doc """
  Persists a processing result with current application configuration.

  This compatibility arity reads configuration when called. Supervised runtime
  workers use `persist_processing_result/3` with a startup-captured policy.
  """
  @spec persist_processing_result(map(), keyword()) :: {:ok, map()} | {:error, term()}
  def persist_processing_result(
        %{
          raw_evidence: %RawEvidence{},
          packet_records: _packet_records,
          transfer_frame_records: _transfer_frame_records,
          protocol_anomalies: _protocol_anomalies,
          outputs: _outputs
        } = processing_result,
        opts \\ []
      ) do
    persist_processing_result(configured_policy(), processing_result, opts)
  end

  @spec persist_processing_result(policy(), map(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def persist_processing_result(
        %{} = policy,
        %{
          raw_evidence: %RawEvidence{},
          packet_records: _packet_records,
          transfer_frame_records: _transfer_frame_records,
          protocol_anomalies: _protocol_anomalies,
          outputs: _outputs
        } = processing_result,
        opts
      )
      when is_list(opts) do
    with :ok <- persist_processing_results(policy, [processing_result], opts) do
      {:ok, processing_result}
    end
  end

  @spec persist_processing_results([map()], keyword()) :: :ok | {:error, term()}
  def persist_processing_results(processing_results, opts \\ [])
      when is_list(processing_results) and is_list(opts) do
    persist_processing_results(configured_policy(), processing_results, opts)
  end

  @spec persist_processing_results(policy(), [map()], keyword()) :: :ok | {:error, term()}
  def persist_processing_results(%{} = policy, processing_results, opts)
      when is_list(processing_results) and is_list(opts) do
    with {:ok, prepared_results} <-
           prepare_processing_results(policy.sinks, processing_results) do
      persist_prepared_processing_results(policy, prepared_results, opts,
        archive_raw_evidence?: true
      )
    end
  end

  @doc """
  Persists only semantic outputs for evidence already owned by a capture
  journal. The independent raw-archive consumer owns archive completion.
  """
  @spec persist_semantic_processing_results([map()], keyword()) :: :ok | {:error, term()}
  def persist_semantic_processing_results(processing_results, opts \\ [])
      when is_list(processing_results) and is_list(opts) do
    persist_semantic_processing_results(configured_policy(), processing_results, opts)
  end

  @spec persist_semantic_processing_results(policy(), [map()], keyword()) ::
          :ok | {:error, term()}
  def persist_semantic_processing_results(%{} = policy, processing_results, opts)
      when is_list(processing_results) and is_list(opts) do
    with {:ok, prepared_results} <-
           prepare_processing_results(policy.sinks, processing_results) do
      persist_prepared_processing_results(policy, prepared_results, opts,
        archive_raw_evidence?: false
      )
    end
  end

  @doc """
  The outputs every sink of the policy consumes, or `{:unsupported_output, output}` for the first
  one no sink accepts: checked before anything is written.
  """
  @spec telemetry_samples(Sinks.t(), [term()]) :: {:ok, [Sample.t()]} | {:error, term()}
  def telemetry_samples(sinks, outputs) when is_list(sinks) and is_list(outputs) do
    validate_outputs(sinks, outputs)
  end

  @spec persist_semantic_timer_result(MissionRuntimeSpec.t(), Result.t(), [Sample.t()], keyword()) ::
          :ok | {:error, term()}
  def persist_semantic_timer_result(
        %MissionRuntimeSpec{} = runtime_spec,
        %Result{} = result,
        samples,
        opts \\ []
      )
      when is_list(samples) and is_list(opts) do
    persist_semantic_timer_result(configured_policy(), runtime_spec, result, samples, opts)
  end

  @spec persist_semantic_timer_result(
          policy(),
          MissionRuntimeSpec.t(),
          Result.t(),
          [Sample.t()],
          keyword()
        ) :: :ok | {:error, term()}
  def persist_semantic_timer_result(
        %{} = policy,
        %MissionRuntimeSpec{} = runtime_spec,
        %Result{} = result,
        samples,
        opts
      )
      when is_list(samples) and is_list(opts) do
    at = Keyword.fetch!(opts, :at)
    timer_key = Keyword.fetch!(opts, :timer_key)

    evidence =
      RawEvidence.new(%{
        evidence_id: ContentHash.term_sha256({runtime_spec.runtime_basis_sha256, timer_key, at}),
        mission_id: runtime_spec.mission_id,
        source_ref: "semantic_timer:" <> timer_key,
        source_time: at,
        receipt_time: at,
        raw: <<>>
      })

    prepared = %{
      raw_evidence: evidence,
      telemetry_samples: samples,
      semantic_result: result,
      observation_context: MissionRuntimeSpec.observation_context(runtime_spec),
      # The timer streams' ordinals (DECISIONS #99), resolved by the partition owner.
      effect_ordinals: Keyword.get(opts, :effect_ordinals, %{})
    }

    prepared =
      Map.merge(
        prepared,
        Sinks.annotate_all(policy.sinks, %{plans: runtime_spec.runtime_plans, result: result})
      )

    Sinks.persist_all(policy.sinks, [prepared], recorded_at: at, event_bus: policy.event_bus)
  end

  @spec persist_managed_runtime_records(
          [ManagedCapabilityRecord.t()],
          [ManagedActionRequest.t()],
          [ManagedTimerEvent.t()]
        ) ::
          :ok | {:error, term()}
  def persist_managed_runtime_records(capability_records, action_requests, timer_events)
      when is_list(capability_records) and is_list(action_requests) and is_list(timer_events) do
    persist_managed_runtime_records(EventBus, capability_records, action_requests, timer_events)
  end

  @spec persist_managed_runtime_records(
          EventBus.server(),
          [ManagedCapabilityRecord.t()],
          [ManagedActionRequest.t()],
          [ManagedTimerEvent.t()]
        ) :: :ok | {:error, term()}
  def persist_managed_runtime_records(
        event_bus,
        capability_records,
        action_requests,
        timer_events
      )
      when is_list(capability_records) and is_list(action_requests) and is_list(timer_events) do
    Multi.new()
    |> add_managed_capability_record_inserts(capability_records)
    |> add_managed_action_request_inserts(action_requests)
    |> add_managed_timer_event_inserts(timer_events)
    |> Repo.transaction()
    |> case do
      {:ok, _changes} ->
        Facts.publish(event_bus, %ManagedRecordsPersisted{
          capability_records: capability_records,
          action_requests: action_requests,
          timer_events: timer_events,
          persisted_at: DateTime.utc_now()
        })

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  @spec persist_transport_runtime_records(
          [TransportCapabilityRecord.t()],
          [TransportActionRequest.t()],
          [TransportTimerEvent.t()]
        ) ::
          :ok | {:error, term()}
  def persist_transport_runtime_records(capability_records, action_requests, timer_events)
      when is_list(capability_records) and is_list(action_requests) and is_list(timer_events) do
    persist_transport_runtime_records(EventBus, capability_records, action_requests, timer_events)
  end

  @spec persist_transport_runtime_records(
          EventBus.server(),
          [TransportCapabilityRecord.t()],
          [TransportActionRequest.t()],
          [TransportTimerEvent.t()]
        ) :: :ok | {:error, term()}
  def persist_transport_runtime_records(
        event_bus,
        capability_records,
        action_requests,
        timer_events,
        protocol_checkpoint \\ nil
      )
      when is_list(capability_records) and is_list(action_requests) and is_list(timer_events) do
    Multi.new()
    |> add_transport_capability_record_inserts(capability_records)
    |> add_transport_action_request_inserts(action_requests)
    |> add_transport_timer_event_inserts(timer_events)
    |> TransportRecords.add_send_confirmations(action_requests)
    |> TransportRecords.add_protocol_checkpoint(
      protocol_checkpoint,
      capability_records,
      action_requests,
      timer_events
    )
    |> Multi.run(:transport_capability_operational_events, fn repo, _changes ->
      capability_records
      |> Enum.map(&TransportEvents.from_transport_capability_record/1)
      |> persist_operational_events(repo)
    end)
    |> Multi.run(:transport_action_operational_events, fn repo, _changes ->
      action_requests
      |> Enum.map(&TransportEvents.from_transport_action_request/1)
      |> persist_operational_events(repo)
    end)
    |> Multi.run(:transport_timer_operational_events, fn repo, _changes ->
      timer_events
      |> Enum.map(&TransportEvents.from_transport_timer_event/1)
      |> persist_operational_events(repo)
    end)
    |> Repo.transaction()
    |> case do
      {:ok, _changes} ->
        Facts.publish(event_bus, %TransportRecordsPersisted{
          capability_records: capability_records,
          action_requests: action_requests,
          timer_events: timer_events,
          persisted_at: DateTime.utc_now()
        })

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  @spec persist_downlink_combiner_records(
          [DownlinkObservation.t()],
          [CombinedDownlinkRecord.t()],
          [DownlinkDiagnostic.t()]
        ) ::
          :ok | {:error, term()}
  def persist_downlink_combiner_records(observations, combined_records, diagnostics)
      when is_list(observations) and is_list(combined_records) and is_list(diagnostics) do
    persist_downlink_combiner_records(EventBus, observations, combined_records, diagnostics)
  end

  @spec persist_downlink_combiner_records(
          EventBus.server(),
          [DownlinkObservation.t()],
          [CombinedDownlinkRecord.t()],
          [DownlinkDiagnostic.t()]
        ) :: :ok | {:error, term()}
  def persist_downlink_combiner_records(event_bus, observations, combined_records, diagnostics)
      when is_list(observations) and is_list(combined_records) and is_list(diagnostics) do
    Multi.new()
    |> add_downlink_observation_inserts(observations)
    |> add_combined_downlink_record_inserts(combined_records)
    |> add_downlink_diagnostic_inserts(diagnostics)
    |> Repo.transaction()
    |> case do
      {:ok, _changes} ->
        Facts.publish(event_bus, %DownlinkRecordsPersisted{
          observations: observations,
          combined_records: combined_records,
          diagnostics: diagnostics,
          persisted_at: DateTime.utc_now()
        })

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  defp validate_outputs(sinks, outputs) when is_list(outputs) do
    outputs
    |> Enum.reduce_while({:ok, []}, fn output, {:ok, acc} ->
      if Sinks.accepts?(sinks, output),
        do: {:cont, {:ok, [output | acc]}},
        else: {:halt, {:error, {:unsupported_output, output}}}
    end)
    |> case do
      {:ok, outputs} -> {:ok, Enum.reverse(outputs)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp add_managed_capability_record_inserts(%Multi{} = multi, capability_records) do
    ManagedRecords.add_capability_record_inserts(multi, capability_records)
  end

  defp add_managed_action_request_inserts(%Multi{} = multi, action_requests) do
    ManagedRecords.add_action_request_inserts(multi, action_requests)
  end

  defp add_managed_timer_event_inserts(%Multi{} = multi, timer_events) do
    ManagedRecords.add_timer_event_inserts(multi, timer_events)
  end

  defp add_transport_capability_record_inserts(%Multi{} = multi, capability_records) do
    TransportRecords.add_capability_record_inserts(multi, capability_records)
  end

  defp add_transport_action_request_inserts(%Multi{} = multi, action_requests) do
    TransportRecords.add_action_request_inserts(multi, action_requests)
  end

  defp add_transport_timer_event_inserts(%Multi{} = multi, timer_events) do
    TransportRecords.add_timer_event_inserts(multi, timer_events)
  end

  defp add_downlink_observation_inserts(%Multi{} = multi, observations) do
    DownlinkRecords.add_observation_inserts(multi, observations)
  end

  defp add_combined_downlink_record_inserts(%Multi{} = multi, combined_records) do
    DownlinkRecords.add_combined_record_inserts(multi, combined_records)
  end

  defp add_downlink_diagnostic_inserts(%Multi{} = multi, diagnostics) do
    DownlinkRecords.add_diagnostic_inserts(multi, diagnostics)
  end

  defp persist_operational_events(events, repo) when is_list(events) do
    Enum.reduce_while(events, {:ok, []}, fn %OperationalEvent{} = event, {:ok, acc} ->
      case OperationalEvents.persist_event(repo, event) do
        {:ok, %OperationalEvent{} = persisted_event} ->
          {:cont, {:ok, [persisted_event | acc]}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  @doc false
  @spec policy(IngressArchive.policy(), RecordArchive.policy(), Sinks.t(), keyword()) ::
          policy()
  def policy(%{} = ingress_archive, %{} = record_archive, sinks, opts \\ [])
      when is_list(sinks) and is_list(opts) do
    %{
      ingress_archive: ingress_archive,
      record_archive: record_archive,
      sinks: sinks,
      event_bus: Keyword.get(opts, :event_bus, EventBus)
    }
  end

  @doc false
  @spec configured_policy() :: policy()
  def configured_policy, do: Composition.from_application().runtime_persistence_policy

  defp add_prepared_processing_result_inserts(policy, %Multi{} = multi, prepared_results)
       when is_list(prepared_results) do
    # A relay's evidence is the evidence of every origin craft's result it was handed to (#1078
    # E1b-2): it is archived once, and each result adds its own records under it.
    {multi, _seen} =
      Enum.reduce(prepared_results, {multi, MapSet.new()}, fn prepared_result, {acc, seen} ->
        evidence_id = prepared_result.raw_evidence.evidence_id

        acc =
          if MapSet.member?(seen, evidence_id),
            do: acc,
            else:
              IngressArchive.persist_raw_evidence_multi(
                policy.ingress_archive,
                acc,
                prepared_result.raw_evidence
              )

        {RecordArchive.persist_records_multi(
           policy.record_archive,
           acc,
           prepared_result.raw_evidence,
           prepared_result.transfer_frame_records,
           prepared_result.packet_records
         ), MapSet.put(seen, evidence_id)}
      end)

    multi
  end

  defp persist_prepared_processing_results(policy, prepared_results, opts,
         archive_raw_evidence?: archive?
       ) do
    with :ok <- persist_canonical_processing_results(policy, prepared_results),
         :ok <- maybe_archive_raw_evidence(policy.ingress_archive, prepared_results, archive?),
         :ok <-
           RecordArchive.persist_records_many(
             policy.record_archive,
             archive_records_batch(prepared_results)
           ),
         :ok <- flush_archives(RecordArchive, policy.record_archive, prepared_results),
         :ok <-
           Sinks.persist_all(
             policy.sinks,
             prepared_results,
             Keyword.put(opts, :event_bus, policy.event_bus)
           ) do
      publish_processing_results(policy.event_bus, prepared_results)
    end
  end

  defp flush_archives(archive_module, archive_policy, prepared_results) do
    prepared_results
    |> Enum.map(& &1.raw_evidence.mission_id)
    |> Enum.uniq()
    |> Enum.reduce_while(:ok, fn mission_id, :ok ->
      case archive_module.flush(archive_policy, mission_id) do
        :ok -> {:cont, :ok}
        error -> {:halt, error}
      end
    end)
  end

  defp maybe_archive_raw_evidence(_archive_policy, _prepared_results, false), do: :ok

  defp maybe_archive_raw_evidence(archive_policy, prepared_results, true) do
    with :ok <-
           IngressArchive.persist_raw_evidences(
             archive_policy,
             prepared_results |> Enum.map(& &1.raw_evidence) |> Enum.uniq_by(& &1.evidence_id)
           ) do
      flush_archives(IngressArchive, archive_policy, prepared_results)
    end
  end

  # A relay's result carries the results of the origin partitions its packets were handed to (#1078
  # E1b-2): each is persisted as a result of its own, after the relay's.
  defp expand_relayed_results(processing_results) do
    Enum.flat_map(processing_results, fn
      %{relayed_results: [_ | _] = relayed} = result ->
        [Map.delete(result, :relayed_results) | relayed]

      result ->
        [result]
    end)
  end

  defp prepare_processing_results(sinks, processing_results) do
    processing_results
    |> expand_relayed_results()
    |> Enum.reduce_while({:ok, []}, fn
      %{
        raw_evidence: %RawEvidence{} = raw_evidence,
        packet_records: packet_records,
        transfer_frame_records: transfer_frame_records,
        protocol_anomalies: protocol_anomalies,
        outputs: outputs
      } = processing_result,
      {:ok, acc}
      when is_list(packet_records) and is_list(transfer_frame_records) and
             is_list(protocol_anomalies) and is_list(outputs) ->
        case telemetry_samples(sinks, outputs) do
          {:ok, telemetry_samples} ->
            {:cont,
             {:ok,
              [
                %{
                  raw_evidence: raw_evidence,
                  packet_records: packet_records,
                  transfer_frame_records: transfer_frame_records,
                  protocol_anomalies: protocol_anomalies,
                  telemetry_samples: telemetry_samples,
                  semantic_result: Map.get(processing_result, :semantic_result),
                  observation_context: Map.get(processing_result, :observation_context),
                  alarm_rules: Map.get(processing_result, :alarm_rules, %{}),
                  effect_ordinals: Map.get(processing_result, :effect_ordinals, %{}),
                  runtime_spec: Map.get(processing_result, :runtime_spec)
                }
                | acc
              ]}}

          {:error, reason} ->
            {:halt, {:error, reason}}
        end

      _other, {:ok, _acc} ->
        {:halt, {:error, :invalid_processing_results_batch}}
    end)
    |> case do
      {:ok, prepared_results} -> {:ok, Enum.reverse(prepared_results)}
      {:error, reason} -> {:error, reason}
    end
  end

  defp persist_canonical_processing_results(policy, prepared_results) do
    anomalies = protocol_anomalies_from_prepared(prepared_results)

    multi =
      Multi.new()
      |> then(&add_prepared_processing_result_inserts(policy, &1, prepared_results))
      |> RecordArchive.add_anomaly_inserts(anomalies)

    with :ok <- persist_non_empty_multi(multi), do: notify_anomalies(anomalies)
  end

  # After the commit (#1211): the console re-reads the protocol anomalies (`protocol_anomalies`), and
  # a relay refusal opens or grows an attention item (`attention`). Once per mission per batch; the
  # mission channel coalesces what reaches a socket.
  defp notify_anomalies([]), do: :ok

  defp notify_anomalies(anomalies) do
    anomalies
    |> Enum.group_by(& &1.mission_id, & &1.anomaly_kind)
    |> Enum.each(fn {mission_id, kinds} -> notify_mission(mission_id, kinds) end)
  end

  defp notify_mission(mission_id, kinds) do
    case OrganizationScope.organization_id_for_mission(mission_id) do
      nil ->
        :ok

      organization_id ->
        ScopedReadUpdates.publish(:protocol_anomalies_changed, organization_id, mission_id)

        if :relay_origin_unavailable in kinds,
          do: ScopedReadUpdates.publish(:attention_changed, organization_id, mission_id)

        :ok
    end
  end

  defp persist_non_empty_multi(%Multi{} = multi) do
    case Multi.to_list(multi) do
      [] ->
        :ok

      _operations ->
        run_multi(multi)
    end
  end

  defp run_multi(%Multi{} = multi) do
    multi
    |> Repo.transaction()
    |> case do
      {:ok, _changes} ->
        :ok

      {:error, _operation, %Changeset{} = changeset, _changes_so_far} ->
        {:error, changeset}

      {:error, _operation, reason, _changes_so_far} ->
        {:error, reason}
    end
  end

  defp archive_records_batch(prepared_results) when is_list(prepared_results) do
    Enum.map(prepared_results, fn prepared ->
      {
        prepared.raw_evidence,
        prepared.transfer_frame_records,
        prepared.packet_records
      }
    end)
  end

  defp telemetry_samples_from_prepared(prepared_results) when is_list(prepared_results) do
    Enum.flat_map(prepared_results, & &1.telemetry_samples)
  end

  defp publish_processing_results(event_bus, prepared_results) do
    evidence_ids = Enum.map(prepared_results, & &1.raw_evidence.evidence_id)

    Facts.publish(event_bus, %ProcessingResultsPersisted{
      batch_id: ContentHash.term_sha256(evidence_ids),
      evidence_ids: evidence_ids,
      telemetry_samples: telemetry_samples_from_prepared(prepared_results),
      persisted_at: DateTime.utc_now()
    })
  end

  defp protocol_anomalies_from_prepared(prepared_results) when is_list(prepared_results) do
    Enum.flat_map(prepared_results, & &1.protocol_anomalies)
  end
end
