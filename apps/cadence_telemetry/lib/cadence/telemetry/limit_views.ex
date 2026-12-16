defmodule Cadence.Telemetry.LimitViews do
  @moduledoc """
  Read-side queries for limit events and latest limit states.

  A point's latest state, its event history and their watermark are the runtime's alarm states and
  transitions (`Cadence.Telemetry.AlarmEvents`, #451 T3e), as limit events; its definition intervals
  are the bands of the monitoring rules in force over the window (`LimitBands`, #1127). The mission-wide latest states
  (`latest_states_for_mission/3`) still read the ground projection for the legacy readers that
  remain, and go with them.
  """

  alias Cadence.Telemetry.AlarmEvents
  alias Cadence.Telemetry.LimitBands
  alias Cadence.Telemetry.Limits, as: DataLimits
  alias Cadence.Telemetry.Limits.Contracts.{DefinitionInterval, Event}
  alias Cadence.Telemetry.Storage.Contracts.SourceFilters

  @spec latest_state(binary(), binary(), keyword()) :: Event.t() | nil
  def latest_state(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    latest_state_for_scope(nil, mission_id, point_id, opts)
  end

  @spec latest_state(binary(), binary(), binary(), keyword()) :: Event.t() | nil
  def latest_state(organization_id, mission_id, point_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(point_id) and
             is_list(opts) do
    latest_state_for_scope(organization_id, mission_id, point_id, opts)
  end

  # The runtime's alarm states (#451 T3e), as limit events.
  defp latest_state_for_scope(organization_id, mission_id, point_id, opts),
    do: AlarmEvents.latest_state(organization_id, mission_id, point_id, opts)

  @spec latest_states_for_mission(binary(), binary(), keyword()) :: [Event.t()]
  def latest_states_for_mission(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    mission_id
    |> DataLimits.list_latest_limit_states(Keyword.put(opts, :organization_id, organization_id))
    |> filter_source_events(opts)
  end

  @spec event_history(binary(), binary(), keyword()) :: [Event.t()]
  def event_history(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    AlarmEvents.event_history(nil, mission_id, point_id, opts)
  end

  @spec event_history(binary(), binary(), binary(), keyword()) :: [Event.t()]
  def event_history(organization_id, mission_id, point_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(point_id) and
             is_list(opts) do
    AlarmEvents.event_history(organization_id, mission_id, point_id, opts)
  end

  @doc """
  The limit definition intervals of a point: `[]` without an organization (the legacy reader).
  """
  @spec definition_intervals(binary(), binary(), keyword()) :: [DefinitionInterval.t()]
  def definition_intervals(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts),
      do: []

  @doc """
  The bands of a point over a window, from the monitoring rules in force over time (#1127,
  `Cadence.Telemetry.LimitBands`), as definition intervals: `event_type: :monitoring_rule`, the rule's
  id as `limit_definition_id` (no version), the context's name or `DEFAULT` as `limit_set_name`.
  Options: `:from_time`/`:to_time` (or the dashboards' `:from_receipt_time`/`:to_receipt_time`;
  default the last 24 h) and `:spacecraft_id` (without it, the mission-wide entries of every
  revision in force). `[]` for a replay (it runs a binding set, not the generations).
  """
  @spec definition_intervals(binary(), binary(), binary(), keyword()) :: [
          DefinitionInterval.t()
        ]
  def definition_intervals(organization_id, mission_id, point_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(point_id) and
             is_list(opts) do
    organization_id |> definition_bands(mission_id, point_id, opts) |> Map.fetch!(:intervals)
  end

  @doc """
  `definition_intervals/4` with what it couldn't show: `%{intervals, reasons, truncated?}`
  (`reasons`: `:no_generation_in_force`, `:generation_without_per_craft_revisions`; `truncated?`: the
  window held more generations than are read).
  """
  @spec definition_bands(binary(), binary(), binary(), keyword()) :: %{
          intervals: [DefinitionInterval.t()],
          reasons: [atom()],
          truncated?: boolean()
        }
  def definition_bands(organization_id, mission_id, point_id, opts) do
    if replay?(opts) do
      %{intervals: [], reasons: [], truncated?: false}
    else
      bands =
        LimitBands.load(organization_id, mission_id, point_id,
          from_time: opts[:from_time] || opts[:from_receipt_time],
          to_time: opts[:to_time] || opts[:to_receipt_time],
          spacecraft_id: opts[:spacecraft_id]
        )

      %{
        bands
        | intervals:
            Enum.map(
              bands.intervals,
              &band_interval(&1, organization_id, mission_id, point_id, opts)
            )
      }
    end
  end

  defp replay?(opts), do: present?(opts[:replay_run_id]) or opts[:realm] in [:replay, "replay"]

  defp band_interval(band, organization_id, mission_id, point_id, opts) do
    craft = opts[:spacecraft_id]

    %DefinitionInterval{
      definition_activation_key:
        "monitoring:#{band.revision_id}:#{band.policy_id}:#{band.limit_set_name}",
      organization_id: organization_id,
      mission_id: mission_id,
      point_id: point_id,
      limit_set_name: band.limit_set_name,
      scope_type: band.scope,
      scope_ref: if(band.scope == :spacecraft, do: craft),
      event_type: :monitoring_rule,
      limit_definition_id: List.first(band.rule_ids) || band.policy_id,
      active_from: band.from,
      active_to: band.to,
      observed_at: band.from,
      thresholds: band.thresholds,
      metadata: %{
        "revision_id" => band.revision_id,
        "policy_id" => band.policy_id,
        "rule_ids" => band.rule_ids,
        "unrepresented" => band.unrepresented,
        "contexts" => band.contexts,
        "conditional" => band.limit_set_name != "DEFAULT"
      },
      complete?: true
    }
  end

  @spec watermark_result(binary(), binary(), keyword()) :: {:ok, map()} | {:error, term()}
  def watermark_result(mission_id, point_id, opts \\ [])
      when is_binary(mission_id) and is_binary(point_id) and is_list(opts) do
    %{latest: latest, events: events} = AlarmEvents.watermark(nil, mission_id, point_id, opts)
    {:ok, merge_projection_watermarks(latest, events)}
  end

  @spec watermark_result(binary(), binary(), binary(), keyword()) ::
          {:ok, map()} | {:error, term()}
  def watermark_result(organization_id, mission_id, point_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(point_id) and
             is_list(opts) do
    %{latest: latest, events: events} =
      AlarmEvents.watermark(organization_id, mission_id, point_id, opts)

    {:ok, merge_projection_watermarks(latest, events)}
  end

  defp filter_source_events(events, opts) do
    filters = SourceFilters.normalize(opts)

    if limit_event_source_filters?(filters) do
      Enum.filter(events, &source_event_matches?(&1, filters))
    else
      events
    end
  end

  defp source_event_matches?(%Event{} = event, filters) when is_map(filters) do
    storage = storage_provenance(event)

    source_realm_matches?(storage, Map.get(filters, :realm)) and
      source_value_matches?(storage, :replay_run_id, Map.get(filters, :replay_run_id)) and
      source_endpoint_matches?(storage, Map.get(filters, :source_endpoint_ids))
  end

  defp limit_event_source_filters?(filters) when is_map(filters) do
    present?(Map.get(filters, :replay_run_id)) or Map.get(filters, :realm) == "replay" or
      Map.has_key?(filters, :source_endpoint_ids)
  end

  defp storage_provenance(%Event{provenance: provenance}) when is_map(provenance) do
    provenance_value(provenance, :storage) || %{}
  end

  defp storage_provenance(%Event{}), do: %{}

  defp source_value_matches?(_storage, _key, nil), do: true

  defp source_value_matches?(storage, key, expected) do
    storage
    |> provenance_value(key)
    |> compare_source_value(expected)
  end

  defp source_realm_matches?(_storage, nil), do: true
  defp source_realm_matches?(_storage, "flight"), do: true

  defp source_realm_matches?(storage, expected),
    do: source_value_matches?(storage, :realm, expected)

  defp source_endpoint_matches?(_storage, nil), do: true
  defp source_endpoint_matches?(_storage, []), do: true

  defp source_endpoint_matches?(storage, expected_ids) when is_list(expected_ids) do
    case provenance_value(storage, :source_endpoint_id) do
      nil -> false
      actual -> to_string(actual) in expected_ids
    end
  end

  defp compare_source_value(nil, _expected), do: false
  defp compare_source_value(actual, expected), do: to_string(actual) == expected

  defp present?(value) when is_binary(value), do: String.trim(value) != ""
  defp present?(_value), do: false

  defp provenance_value(map, key) when is_map(map) and is_atom(key) do
    Map.get(map, key) || Map.get(map, Atom.to_string(key))
  end

  defp provenance_value(map, key) when is_map(map), do: Map.get(map, key)
  defp provenance_value(_value, _key), do: nil

  defp merge_projection_watermarks(left, right) do
    latest_receipt_time = latest_datetime([left, right], :latest_receipt_time)
    sample_count = sample_count(left) + sample_count(right)

    %{
      complete_through: latest_receipt_time,
      latest_receipt_time: latest_receipt_time,
      retention_starts_at: earliest_datetime([left, right], :retention_starts_at),
      sample_count: sample_count,
      confidence: watermark_confidence(latest_receipt_time, sample_count),
      projection_sources: %{
        latest_state_count: sample_count(left),
        event_count: sample_count(right)
      }
    }
  end

  defp sample_count(nil), do: 0
  defp sample_count(%{sample_count: count}) when is_integer(count), do: count
  defp sample_count(_projection), do: 0

  defp latest_datetime(projections, key) do
    projections
    |> datetimes(key)
    |> Enum.reduce(nil, &later_datetime/2)
  end

  defp earliest_datetime(projections, key) do
    projections
    |> datetimes(key)
    |> Enum.reduce(nil, &earlier_datetime/2)
  end

  defp datetimes(projections, key) do
    projections
    |> Enum.map(fn projection -> projection && Map.get(projection, key) end)
    |> Enum.reject(&is_nil/1)
  end

  defp earlier_datetime(datetime, nil), do: datetime
  defp earlier_datetime(datetime, minimum), do: compare_datetime(datetime, minimum, :lt)

  defp later_datetime(datetime, nil), do: datetime
  defp later_datetime(datetime, maximum), do: compare_datetime(datetime, maximum, :gt)

  defp compare_datetime(datetime, other, comparison) do
    if DateTime.compare(datetime, other) == comparison, do: datetime, else: other
  end

  defp watermark_confidence(%DateTime{}, sample_count) when sample_count > 0, do: :best_effort
  defp watermark_confidence(_latest_receipt_time, _sample_count), do: :unknown
end
