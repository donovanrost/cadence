defmodule Cadence.Reads.RawObservations do
  @moduledoc """
  A point's raw observations for operators (#695): unbucketed, newest first on the receipt or the
  generation clock, every recorded validity state, with the time each was received, its revision,
  and what the data-management decisions say about it. Telemetry's "what is behind this chart".

  **Paged in the database.** A page is one keyset query (`HistoryStore.observation_page/4`:
  `t < ? OR (t = ? AND sample_id < ?)` on the chosen axis), never a window loaded and cut; the cursor
  is the last row's `{time, sample_id}`. `limit` 1 to #{200}, default #{100}.

  **A superseded or conflicting row says so.** `validity` is what the row was recorded as
  (`canonical | duplicate | conflict | superseded | advisory`). A later decision (an operator's or the
  system's `mark_superseded`, `mark_conflict`, `mark_advisory`, the observation identity states) changes
  which row is selected without rewriting the physical row, so `effective` is `canonical` when the
  canonical selection the chart uses (`EffectiveSelection`) keeps the row, and otherwise says why not:
  the recorded state when it isn't canonical, or `not_selected` for a row recorded canonical that a
  decision replaced. One identity-state statement for the page, never per row.

  `revision` is the row's revision number where the backend stores it (QuestDB), else `null`.
  """

  alias Cadence.Reads.Dashboards.ExplorationSampleValue
  alias Cadence.Reads.EntityNames
  alias Cadence.Reads.Replay
  alias Cadence.Telemetry.{EffectiveSelection, HistoryStore, Sample, Storage}

  @default_limit 100
  @max_limit 200
  @validity ~w(canonical duplicate conflict superseded advisory)

  @doc "The recorded validity states a read can filter by."
  @spec validity_states() :: [binary()]
  def validity_states, do: @validity

  @doc """
  One page. Filters: `:spacecraft_id`, `:from`, `:to`, `:time_axis` (`:receipt_time`, the default, or
  `:generation_time`), `:validity` (a list from `validity_states/0`; default all), `:limit`, `:cursor`.
  """
  @spec load(binary(), binary(), binary(), map()) ::
          {:ok, map()} | {:error, :invalid_cursor | :unavailable}
  def load(organization_id, mission_id, point_id, filters) do
    axis = Map.get(filters, :time_axis) || :receipt_time
    limit = page_size(filters[:limit])

    with {:ok, after_key} <- decode_cursor(filters[:cursor]),
         {:ok, rows} <-
           fetch(organization_id, mission_id, point_id, filters, axis, after_key, limit) do
      {page, more?} =
        if length(rows) > limit, do: {Enum.take(rows, limit), true}, else: {rows, false}

      names = EntityNames.load(organization_id, mission_id)
      kept = effective_ids(organization_id, mission_id, page, filters[:realm])

      {:ok,
       %{
         observations: Enum.map(page, &observation(&1, names, kept)),
         next_cursor: if(more?, do: page |> List.last() |> cursor(axis))
       }}
    else
      {:error, :invalid_cursor} -> {:error, :invalid_cursor}
      {:error, _reason} -> {:error, :unavailable}
    end
  end

  # The page's rows: the history store's for flight, simulation and rehearsal (their rows carry
  # `realm`), the run's own outputs for a replay (#697: `Reads.Replay`, scoped by organization and
  # mission). A replay has no recorded validity or revision: it is one coherent re-run.
  defp fetch(
         organization_id,
         mission_id,
         point_id,
         %{realm: :replay} = filters,
         axis,
         after_key,
         limit
       ) do
    {:ok,
     Replay.telemetry_page(organization_id, mission_id, filters[:replay_run_id],
       point_id: point_id,
       spacecraft_id: filters[:spacecraft_id],
       from: filters[:from],
       to: filters[:to],
       time_axis: axis,
       after: after_key,
       limit: limit + 1
     )}
  end

  defp fetch(organization_id, mission_id, point_id, filters, axis, after_key, limit) do
    HistoryStore.observation_page(organization_id, mission_id, point_id,
      spacecraft_id: filters[:spacecraft_id],
      from: filters[:from],
      to: filters[:to],
      time_axis: axis,
      validity_states: filters[:validity],
      realm: filters[:realm] || :flight,
      after: after_key,
      limit: limit + 1
    )
  end

  # The samples of the page the canonical selection keeps, from the identity states of just their
  # identities (one statement). A replay's are all its own.
  defp effective_ids(_org, _mission, [], _realm), do: MapSet.new()
  defp effective_ids(_org, _mission, page, :replay), do: MapSet.new(page, & &1.sample_id)

  defp effective_ids(organization_id, mission_id, page, _realm) do
    identity_ids =
      page
      |> Enum.map(&storage(&1, "observation_identity_id"))
      |> Enum.filter(&is_binary/1)
      |> Enum.uniq()

    states =
      Storage.fetch_observation_identity_states(identity_ids,
        organization_id: organization_id,
        mission_id: mission_id
      )

    page
    |> EffectiveSelection.selected_samples(states, validity_state: :canonical)
    |> MapSet.new(& &1.sample_id)
  end

  defp observation(%Sample{} = sample, names, kept) do
    recorded = storage(sample, "validity_state") || "canonical"

    %{
      sample_id: sample.sample_id,
      spacecraft: sample.spacecraft_id && EntityNames.spacecraft(names, sample.spacecraft_id),
      observed_at: sample.generation_time || sample.receipt_time,
      generation_time: sample.generation_time,
      receipt_time: sample.receipt_time,
      receipt_delay_ms: receipt_delay_ms(sample),
      raw_value: ExplorationSampleValue.project(sample.raw_value),
      engineering_value: ExplorationSampleValue.project(sample.engineering_value),
      quality: to_string(sample.quality_state),
      validity: to_string(recorded),
      revision: revision(sample),
      effective: effective(recorded, MapSet.member?(kept, sample.sample_id)),
      packet_id: sample.packet_id,
      evidence_id: sample.evidence_id,
      source_endpoint: source_endpoint(sample, names),
      realm: sample |> storage("realm") |> then(&(&1 && to_string(&1)))
    }
  end

  defp effective(_recorded, true), do: "canonical"
  defp effective(recorded, false) when recorded in ["canonical", :canonical], do: "not_selected"
  defp effective(recorded, false), do: to_string(recorded)

  defp receipt_delay_ms(%Sample{generation_time: nil}), do: nil

  defp receipt_delay_ms(%Sample{generation_time: generated, receipt_time: received}),
    do: DateTime.diff(received, generated, :millisecond)

  defp revision(sample) do
    case storage(sample, "revision") do
      revision when is_integer(revision) -> revision
      _none -> nil
    end
  end

  defp source_endpoint(sample, names) do
    case storage(sample, "source_endpoint_id") do
      id when is_binary(id) and id != "" -> EntityNames.endpoint(names, id)
      _none -> nil
    end
  end

  defp storage(%Sample{provenance: provenance}, key) when is_map(provenance) do
    storage = Map.get(provenance, "storage") || Map.get(provenance, :storage) || %{}
    Map.get(storage, key) || Map.get(storage, safe_atom(key))
  end

  defp storage(_sample, _key), do: nil

  # The keys are this module's own literals.
  defp safe_atom("revision"), do: :revision
  defp safe_atom("validity_state"), do: :validity_state
  defp safe_atom("realm"), do: :realm
  defp safe_atom("source_endpoint_id"), do: :source_endpoint_id
  defp safe_atom("observation_identity_id"), do: :observation_identity_id
  defp safe_atom(_key), do: nil

  defp cursor(%Sample{} = sample, axis) do
    time =
      if axis == :generation_time,
        do: sample.generation_time || sample.receipt_time,
        else: sample.receipt_time

    Base.url_encode64("#{DateTime.to_iso8601(time)}|#{sample.sample_id}", padding: false)
  end

  defp decode_cursor(nil), do: {:ok, nil}

  defp decode_cursor(cursor) when is_binary(cursor) do
    with {:ok, decoded} <- Base.url_decode64(cursor, padding: false),
         [at, id] when id != "" <- String.split(decoded, "|", parts: 2),
         {:ok, time, 0} <- DateTime.from_iso8601(at) do
      {:ok, {time, id}}
    else
      _bad -> {:error, :invalid_cursor}
    end
  end

  defp page_size(nil), do: @default_limit
  defp page_size(limit) when is_integer(limit), do: limit |> max(1) |> min(@max_limit)
end
