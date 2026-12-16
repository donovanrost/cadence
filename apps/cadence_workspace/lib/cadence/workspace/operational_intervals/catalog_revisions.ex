defmodule Cadence.Workspace.OperationalIntervals.CatalogRevisions do
  @moduledoc """
  Effective intervals of catalog revisions, one per `catalog_revision_registered` event, closed by the next revision of the same catalog database.
  """

  import Cadence.Platform.OperationalEvents.Contracts.IntervalFilters

  alias Cadence.Platform.OperationalEvents
  alias Cadence.Platform.OperationalEvents.Contracts.EffectiveInterval
  alias Cadence.Platform.OperationalEvents.Contracts.Event

  @spec catalog_revision_intervals(binary(), keyword()) :: [EffectiveInterval.t()]
  def catalog_revision_intervals(mission_id, opts \\ [])
      when is_binary(mission_id) and is_list(opts) do
    build_catalog_revision_intervals(nil, mission_id, opts)
  end

  @spec catalog_revision_intervals(binary(), binary(), keyword()) :: [EffectiveInterval.t()]
  def catalog_revision_intervals(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    build_catalog_revision_intervals(organization_id, mission_id, opts)
  end

  defp build_catalog_revision_intervals(organization_id, mission_id, opts) do
    organization_id
    |> catalog_revision_events(mission_id, opts)
    |> Enum.group_by(&catalog_database_id/1)
    |> Enum.flat_map(fn {_catalog_database_id, revision_events} ->
      revision_events
      |> Enum.sort_by(&event_sort_key/1)
      |> catalog_revision_events_to_intervals()
    end)
    |> maybe_filter_subject_id(Keyword.get(opts, :catalog_revision_id))
    |> maybe_filter_interval_payload(
      :catalog_database_id,
      Keyword.get(opts, :catalog_database_id)
    )
    |> maybe_filter_interval_payload(:catalog_family, Keyword.get(opts, :catalog_family))
    |> maybe_filter_at(Keyword.get(opts, :at))
    |> Enum.filter(&EffectiveInterval.overlaps?(&1, from_time(opts), to_time(opts)))
    |> order_intervals(Keyword.get(opts, :order, :asc))
  end

  defp catalog_revision_events(organization_id, mission_id, opts) do
    event_opts = [
      source_record_kind: :catalog_revision,
      order: :asc,
      limit: Keyword.get(opts, :event_limit, 1_000)
    ]

    if is_binary(organization_id) do
      OperationalEvents.list_events(organization_id, mission_id, event_opts)
    else
      OperationalEvents.list_events(mission_id, event_opts)
    end
  end

  defp catalog_revision_events_to_intervals(events) do
    events
    |> Enum.with_index()
    |> Enum.map(fn {%Event{} = event, index} ->
      next_event = Enum.at(events, index + 1)
      catalog_revision_interval(event, next_event)
    end)
  end

  defp catalog_revision_interval(%Event{} = event, next_event) do
    starts_at = event.effective_at || event.occurred_at
    ends_at = next_event && (next_event.effective_at || next_event.occurred_at)
    catalog_revision_id = payload_value(event, :catalog_revision_id) || subject_id(event)

    %EffectiveInterval{
      interval_id: "effective_interval:catalog_revision:#{event.event_id}",
      organization_id: event.organization_id,
      mission_id: event.mission_id,
      kind: :catalog_revision,
      subject_kind: :catalog_revision,
      subject_id: catalog_revision_id,
      starts_at: starts_at,
      ends_at: ends_at,
      source_event_id: event.event_id,
      superseded_by_event_id: next_event && next_event.event_id,
      payload: %{
        "catalog_revision_id" => catalog_revision_id,
        "catalog_database_id" => payload_value(event, :catalog_database_id),
        "revision_number" => payload_value(event, :revision_number),
        "revision_label" => payload_value(event, :revision_label),
        "catalog_family" => payload_value(event, :catalog_family),
        "artifact_id" => payload_value(event, :artifact_id),
        "import_run_id" => payload_value(event, :import_run_id),
        "mission_model_layer_id" => payload_value(event, :mission_model_layer_id),
        "mission_model_revision_id" => payload_value(event, :mission_model_revision_id),
        "content_sha256" => payload_value(event, :content_sha256)
      },
      metadata: %{
        "source_record_kind" => causality_value(event, :source_record_kind),
        "source_record_id" => causality_value(event, :source_record_id)
      }
    }
  end

  defp catalog_database_id(%Event{} = event), do: payload_value(event, :catalog_database_id)
end
