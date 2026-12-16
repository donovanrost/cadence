defmodule Cadence.DataConnections.SourceState.Contracts.SourceStateEvents do
  @moduledoc """
  Operational events of a source's health and watermark (the operational event vocabulary of this
  feature): `source_health_*` and `source_watermark_*`, built from a `DataSources.SourceHealthEvent` or
  `SourceWatermarkEvent`. The watermark history ages out under `watermark`, a contact's settled
  watermark (`source_watermark_settled`, newest kept) under `settled`, health under `health`.
  """

  @behaviour Cadence.Platform.OperationalEvents.Contracts.Vocabulary

  import Cadence.Platform.OperationalEvents.Contracts.Fields

  alias Cadence.DataConnections.SourceHealth.Contracts.SourceHealthEvent
  alias Cadence.DataConnections.SourceWatermarks.Contracts.SourceWatermarkEvent
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @impl true
  def kinds do
    Enum.map(
      [
        :source_health_degraded,
        :source_health_recovered,
        :source_health_unavailable,
        :source_health_unknown
      ],
      &%{kind: &1, retention: :health}
    ) ++
      Enum.map(
        [
          :source_watermark_advanced,
          :source_watermark_caught_up,
          :source_watermark_changed,
          :source_watermark_observed,
          :source_watermark_retreated,
          :source_watermark_unknown
        ],
        &%{kind: &1, retention: :watermark}
      ) ++ [%{kind: :source_watermark_settled, retention: :settled}]
  end

  @impl true
  def retention_classes do
    [
      %{name: :watermark, floor_window?: true},
      %{name: :settled, keep_newest_per_subject?: true},
      %{name: :health}
    ]
  end

  @impl true
  def subject_kinds, do: [:data_source]

  @impl true
  def source_record_kinds, do: [:source_health_event, :source_watermark_event]

  def from_source_health_event(%SourceHealthEvent{} = source_event) do
    Event.new(%{
      event_id:
        scoped_event_id(
          :source_health_event,
          source_event.source_health_event_id,
          source_event.replay_run_id
        ),
      organization_id: source_event.organization_id,
      mission_id: source_event.mission_id,
      occurred_at: source_event.observed_at,
      recorded_at: source_event.observed_at,
      effective_at: source_event.observed_at,
      category: :data_source,
      kind: source_health_kind(source_event.event_type),
      severity: source_health_severity(source_event.source_health),
      actor: %{kind: :system},
      subject: %{kind: :data_source, id: source_event.data_source_id},
      scope: source_event_scope(source_event),
      causality: %{
        correlation_id: source_event.source_health_key,
        source_record_kind: :source_health_event,
        source_record_id: source_event.source_health_event_id,
        replay_run_id: source_event.replay_run_id
      },
      payload:
        Map.merge(source_event_scope(source_event), %{
          source_health_event_id: source_event.source_health_event_id,
          source_health_key: source_event.source_health_key,
          event_type: source_event.event_type,
          source_health: source_event.source_health,
          previous_source_health: source_event.previous_source_health,
          reason: source_event.reason,
          source_payload: source_event.payload
        }),
      previous: %{source_health: source_event.previous_source_health},
      current: %{
        source_health: source_event.source_health,
        reason: source_event.reason
      },
      metadata: source_event.payload
    })
  end

  def from_source_watermark_event(%SourceWatermarkEvent{} = source_event) do
    Event.new(%{
      event_id:
        scoped_event_id(
          :source_watermark_event,
          source_event.source_watermark_event_id,
          source_event.replay_run_id
        ),
      organization_id: source_event.organization_id,
      mission_id: source_event.mission_id,
      occurred_at: source_event.observed_at,
      recorded_at: source_event.observed_at,
      effective_at: source_event.observed_at,
      category: :data_source,
      kind: source_watermark_kind(source_event.event_type),
      severity: source_watermark_severity(source_event.event_type),
      actor: %{kind: :system},
      subject: %{kind: :data_source, id: source_event.data_source_id},
      scope: source_event_scope(source_event),
      causality: %{
        correlation_id: source_event.source_watermark_key,
        source_record_kind: :source_watermark_event,
        source_record_id: source_event.source_watermark_event_id,
        replay_run_id: source_event.replay_run_id
      },
      payload:
        Map.merge(source_event_scope(source_event), %{
          source_watermark_event_id: source_event.source_watermark_event_id,
          source_watermark_key: source_event.source_watermark_key,
          event_type: source_event.event_type,
          complete_through: source_event.complete_through,
          previous_complete_through: source_event.previous_complete_through,
          latest_receipt_time: source_event.latest_receipt_time,
          previous_latest_receipt_time: source_event.previous_latest_receipt_time,
          retention_starts_at: source_event.retention_starts_at,
          previous_retention_starts_at: source_event.previous_retention_starts_at,
          sample_count: source_event.sample_count,
          confidence: source_event.confidence,
          reason: source_event.reason,
          source_payload: source_event.payload
        }),
      previous: %{
        complete_through: source_event.previous_complete_through,
        latest_receipt_time: source_event.previous_latest_receipt_time,
        retention_starts_at: source_event.previous_retention_starts_at
      },
      current: %{
        complete_through: source_event.complete_through,
        latest_receipt_time: source_event.latest_receipt_time,
        retention_starts_at: source_event.retention_starts_at,
        sample_count: source_event.sample_count,
        confidence: source_event.confidence,
        reason: source_event.reason
      },
      metadata: source_event.payload
    })
  end

  defp source_health_kind(:degraded), do: :source_health_degraded
  defp source_health_kind(:recovered), do: :source_health_recovered
  defp source_health_kind(:unavailable), do: :source_health_unavailable
  defp source_health_kind(:unknown), do: :source_health_unknown

  defp source_health_severity(:healthy), do: :info
  defp source_health_severity(:degraded), do: :warning
  defp source_health_severity(:unavailable), do: :error
  defp source_health_severity(:unknown), do: :warning

  defp source_watermark_kind(:observed), do: :source_watermark_observed
  defp source_watermark_kind(:advanced), do: :source_watermark_advanced
  defp source_watermark_kind(:retreated), do: :source_watermark_retreated
  defp source_watermark_kind(:changed), do: :source_watermark_changed
  defp source_watermark_kind(:unknown), do: :source_watermark_unknown

  defp source_watermark_severity(:retreated), do: :warning
  defp source_watermark_severity(:unknown), do: :warning
  defp source_watermark_severity(_event_type), do: :info

  defp source_event_scope(source_event) do
    %{
      logical_source: Map.get(source_event, :logical_source),
      data_source_id: Map.get(source_event, :data_source_id),
      source_binding_id: Map.get(source_event, :source_binding_id),
      data_realm: Map.get(source_event, :realm),
      replay_run_id: Map.get(source_event, :replay_run_id),
      dataset: Map.get(source_event, :dataset)
    }
    |> compact()
  end
end
