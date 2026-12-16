defmodule Cadence.Telemetry.Query.Execution do
  @moduledoc false
  # Runs a query: exactly one store call per point (history, decimated, watermark, latest), then
  # for latest and history one batch read of the observation identity states on the samples.
  # Reads wraps every call in its own timeout and circuit breaker; nothing here spawns a process.

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Telemetry.Query.Contracts.{Query, Result, Target}
  alias Cadence.Telemetry.Query.Contracts.SampleQuery
  alias Cadence.Telemetry.Query.StoreOptions
  alias Cadence.Telemetry.Storage.{CurrentValueStore, HistoryStore}
  alias Cadence.Telemetry.Storage.Storage, as: TelemetryStorage

  @spec run(Query.t(), Target.t()) :: {:ok, Result.t()} | {:error, Result.failure()}
  def run(%Query{organization_id: organization_id}, %Target{})
      when not is_binary(organization_id) do
    {:error, %{point_id: nil, reason: :missing_tenant_context}}
  end

  def run(%Query{kind: :latest} = query, %Target{} = target) do
    opts = StoreOptions.latest(query, target)

    points =
      Enum.map(query.point_ids, fn point_id ->
        samples = query |> latest_sample(target, point_id, opts) |> List.wrap()
        point(point_id, samples: samples)
      end)

    {:ok, with_identity_states(query, target, %Result{kind: :latest, points: points})}
  end

  def run(%Query{kind: :history} = query, %Target{} = target) do
    opts = StoreOptions.history(query, target)

    query.point_ids
    |> reduce_points(fn point_id ->
      case history(query, target, point_id, opts) do
        {:ok, samples, diagnostics} ->
          {:ok, point(point_id, samples: samples, diagnostics: diagnostics)}

        {:error, reason} ->
          {:error, reason}
      end
    end)
    |> case do
      {:ok, points} ->
        {:ok, with_identity_states(query, target, %Result{kind: :history, points: points})}

      {:error, _failure} = error ->
        error
    end
  end

  def run(%Query{kind: :decimated} = query, %Target{} = target) do
    opts = StoreOptions.decimated(query, target)

    query.point_ids
    |> reduce_points(fn point_id ->
      case decimated(query, target, point_id, opts) do
        {:ok, buckets, diagnostics} ->
          {:ok, point(point_id, buckets: buckets, diagnostics: diagnostics)}

        {:error, reason} ->
          {:error, reason}
      end
    end)
    |> case do
      {:ok, points} -> {:ok, %Result{kind: :decimated, points: points}}
      {:error, _failure} = error -> error
    end
  end

  def run(%Query{kind: :watermark} = query, %Target{} = target) do
    opts = StoreOptions.watermark(query, target)

    points =
      Enum.map(query.point_ids, fn point_id ->
        watermark =
          target
          |> history_policy()
          |> HistoryStore.sample_watermark_result(
            query.mission_id,
            point_id,
            Keyword.put_new(opts, :organization_id, query.organization_id)
          )
          |> normalize_watermark()

        point(point_id, watermark: watermark)
      end)

    {:ok, %Result{kind: :watermark, points: points, watermark: aggregate_watermark(points)}}
  end

  @spec inspect_sample(SampleQuery.t(), Target.t()) ::
          {:ok, %{organization_id: binary(), sample: Sample.t()}} | {:error, term()}
  def inspect_sample(%{query: query}, %Target{history_store_policy: policy} = target)
      when is_map(policy) do
    read_opts =
      Enum.reject(
        [
          http_endpoint: target.http_endpoint,
          headers: target.headers,
          source_connection_profile: target.connection_profile,
          source_connection_material: target.connection_material
        ],
        fn {_key, value} -> is_nil(value) end
      )

    with {:ok, sample} <- HistoryStore.fetch_sample(policy, query, read_opts) do
      # The history facade already compared the backend's stored tenant identity with this
      # query before returning the sample.
      {:ok, %{organization_id: query.organization_id, sample: sample}}
    end
  end

  def inspect_sample(_sample_query, %Target{}), do: {:error, :missing_physical_sample_policy}

  defp point(point_id, fields) do
    samples = Keyword.get(fields, :samples, [])

    %{
      point_id: point_id,
      samples: samples,
      buckets: Keyword.get(fields, :buckets, []),
      diagnostics: Keyword.get(fields, :diagnostics, %{}),
      identity_ids: samples |> Enum.flat_map(&sample_identity_ids/1) |> Enum.uniq(),
      watermark: Keyword.get(fields, :watermark)
    }
  end

  defp reduce_points(point_ids, fun) do
    point_ids
    |> Enum.reduce_while({:ok, []}, fn point_id, {:ok, points} ->
      case fun.(point_id) do
        {:ok, point} -> {:cont, {:ok, [point | points]}}
        {:error, reason} -> {:halt, {:error, %{point_id: point_id, reason: reason}}}
      end
    end)
    |> case do
      {:ok, points} -> {:ok, Enum.reverse(points)}
      {:error, _failure} = error -> error
    end
  end

  # A replay or an as-of bound reads the newest receipt-time sample from history; otherwise the
  # current value.
  defp latest_sample(query, target, point_id, opts) do
    opts = Keyword.put_new(opts, :organization_id, query.organization_id)

    if replay_run_id?(opts) or match?(%DateTime{}, Keyword.get(opts, :to_receipt_time)) do
      target
      |> history_policy()
      |> HistoryStore.sample_history(
        query.mission_id,
        point_id,
        opts |> Keyword.put(:order, :desc) |> Keyword.put(:limit, 1)
      )
      |> List.first()
    else
      target
      |> current_value_policy()
      |> CurrentValueStore.latest_value(query.mission_id, point_id, opts)
    end
  end

  defp history(query, target, point_id, opts) do
    target
    |> history_policy()
    |> HistoryStore.sample_history_result(
      query.mission_id,
      point_id,
      Keyword.put_new(opts, :organization_id, query.organization_id)
    )
    |> case do
      {:ok, %{samples: samples, diagnostics: diagnostics}}
      when is_list(samples) and is_map(diagnostics) ->
        {:ok, samples, diagnostics}

      {:error, reason} ->
        {:error, reason}

      other ->
        {:error, {:invalid_history_result, other}}
    end
  end

  defp decimated(query, target, point_id, opts) do
    target
    |> history_policy()
    |> HistoryStore.decimated_sample_history_result(
      query.mission_id,
      point_id,
      Keyword.put_new(opts, :organization_id, query.organization_id)
    )
    |> case do
      # The history facade already normalizes the backend's reply to this shape.
      {:ok, %{buckets: buckets, diagnostics: diagnostics}} ->
        {:ok, buckets, diagnostics}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp replay_run_id?(opts) do
    case Keyword.get(opts, :replay_run_id) do
      value when is_binary(value) -> String.trim(value) != ""
      _value -> false
    end
  end

  defp history_policy(%Target{history_store_policy: policy}) when is_map(policy), do: policy
  defp history_policy(%Target{}), do: HistoryStore.configured_policy()

  defp current_value_policy(%Target{current_value_store_policy: policy}) when is_map(policy),
    do: policy

  defp current_value_policy(%Target{}), do: CurrentValueStore.configured_policy()

  defp with_identity_states(%Query{} = query, %Target{} = target, %Result{} = result) do
    case result.points |> Enum.flat_map(& &1.identity_ids) |> Enum.uniq() do
      [] ->
        result

      ids ->
        states =
          ids
          |> TelemetryStorage.fetch_observation_identity_states(
            StoreOptions.identity_state_lookup(query, target)
          )
          |> identity_state_list()
          |> Map.new(&{&1.observation_identity_id, &1})

        %Result{result | identity_states: states}
    end
  end

  defp identity_state_list(states) when is_list(states), do: states
  defp identity_state_list({:ok, states}) when is_list(states), do: states
  defp identity_state_list(_other), do: []

  defp normalize_watermark({:ok, result}) when is_map(result), do: result
  defp normalize_watermark({:error, reason}), do: %{confidence: :unknown, error: inspect(reason)}
  defp normalize_watermark(result) when is_map(result), do: result
  defp normalize_watermark(other), do: %{confidence: :unknown, error: inspect(other)}

  defp aggregate_watermark(points) do
    marks = Enum.map(points, & &1.watermark)

    if Enum.all?(marks, &(Map.get(&1, :confidence) in [:authoritative, :best_effort])) do
      %{
        confidence: :best_effort,
        complete_through: extreme(marks, :complete_through, :lt),
        latest_receipt_time: extreme(marks, :latest_receipt_time, :gt),
        retention_starts_at: extreme(marks, :retention_starts_at, :lt)
      }
    else
      %{
        confidence: :unknown,
        complete_through: nil,
        latest_receipt_time: nil,
        retention_starts_at: nil
      }
    end
  end

  defp extreme(marks, key, wanted) do
    marks
    |> Enum.map(&Map.get(&1, key))
    |> Enum.reject(&is_nil/1)
    |> Enum.reduce(nil, fn
      datetime, nil -> datetime
      datetime, best -> if DateTime.compare(datetime, best) == wanted, do: datetime, else: best
    end)
  end

  defp sample_identity_ids(%Sample{} = sample) do
    [
      storage_value(sample.provenance, :observation_identity_id),
      metadata_value(sample.provenance, :observation_identity_id)
    ]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
  end

  defp storage_value(provenance, key) when is_map(provenance) do
    provenance
    |> metadata_value(:storage)
    |> metadata_value(key)
  end

  defp storage_value(_provenance, _key), do: nil

  defp metadata_value(metadata, key) when is_map(metadata) do
    Map.get(metadata, key, Map.get(metadata, Atom.to_string(key)))
  end

  defp metadata_value(_metadata, _key), do: nil
end
