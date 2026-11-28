defmodule Cadence.Telemetry.Storage.QuestDB.ObservationPage do
  @moduledoc """
  One keyset page of a point's raw observations from QuestDB (#695), newest first on the chosen time
  axis, with every recorded validity state and each row's `revision`. Unlike the history reads it
  applies no selection: the physical rows are what the operator inspects.

  The page is the query: `:after` (`{time, sample_id}`, the previous page's last row) is a predicate
  (`t < ? OR (t = ? AND sample_id < ?)`), `:limit` the page size. `:time_axis` is `:receipt_time` (the
  default, the row's `receipt_time`) or `:generation_time` (its `observed_at`); `:from` / `:to`
  bound that axis; `:validity_states` is a list of recorded states.

  The cursor times and the row's `observed_at` / `revision` come back in each sample's
  `provenance["storage"]`.
  """

  alias Cadence.Telemetry.SourceFilters
  alias Cadence.Telemetry.Storage.QuestDB.{ObservationReader, SQL}

  @columns ObservationReader.select_columns() ++ ["revision", "observed_at"]

  @spec page(binary(), binary(), keyword()) ::
          {:ok, [Cadence.Telemetry.Sample.t()]} | {:error, term()}
  def page(mission_id, point_id, opts) when is_binary(mission_id) and is_binary(point_id) do
    with :ok <- organization(opts),
         :ok <- ObservationReader.validate_read_context(opts),
         {sql, params} <- query(mission_id, point_id, opts),
         {:ok, result} <- ObservationReader.exec(render(sql, params), opts) do
      {:ok, ObservationReader.samples_from_result(result)}
    end
  end

  # A tenant read always names its organization: the page is never scoped by mission alone.
  defp organization(opts) do
    case Keyword.get(opts, :organization_id) do
      id when is_binary(id) and id != "" -> :ok
      _missing -> {:error, {:missing_field, :organization_id}}
    end
  end

  @spec query(binary(), binary(), keyword()) :: {binary(), [term()]}
  def query(mission_id, point_id, opts) do
    axis = axis_column(opts)

    filters =
      [
        {"mission_id = ?", mission_id},
        {"point_id = ?", point_id},
        {"realm = ?", ObservationReader.symbol_opt(opts, :realm, :flight)}
      ]
      |> maybe(opts, :organization_id, "organization_id = ?")
      |> maybe(opts, :spacecraft_id, "spacecraft_id = ?")
      |> maybe(opts, :data_source_id, "data_source_id = ?")
      |> ObservationReader.maybe_filter("binding_id = ?", SourceFilters.binding_id(opts))
      |> ObservationReader.maybe_filter("replay_run_id = ?", SourceFilters.replay_run_id(opts))
      |> ObservationReader.maybe_filter_source_endpoints(opts)
      |> ObservationReader.maybe_filter("#{axis} >= ?", timestamp(opts[:from]))
      |> ObservationReader.maybe_filter("#{axis} <= ?", timestamp(opts[:to]))
      |> validity(opts[:validity_states])
      |> keyset(axis, opts[:after])

    {where_sql, params} = ObservationReader.where_sql_and_params(filters)

    sql = """
    SELECT #{Enum.join(@columns, ", ")}
    FROM telemetry_observations
    WHERE #{where_sql}
    ORDER BY #{axis} DESC, sample_id DESC
    LIMIT #{limit(opts)}
    """

    {String.trim(sql), params}
  end

  defp axis_column(opts) do
    case opts[:time_axis] do
      axis when axis in [:generation_time, "generation_time"] -> "observed_at"
      _receipt -> "receipt_time"
    end
  end

  defp maybe(filters, opts, key, sql),
    do: ObservationReader.maybe_filter(filters, sql, Keyword.get(opts, key))

  defp validity(filters, nil), do: filters
  defp validity(filters, []), do: filters ++ [{"1 = 0", []}]

  defp validity(filters, states) when is_list(states) do
    placeholders = Enum.map_join(states, ", ", fn _state -> "?" end)
    filters ++ [{"validity_state IN (#{placeholders})", states}]
  end

  # `t < ? OR (t = ? AND sample_id < ?)`: the next page starts after the last row seen.
  defp keyset(filters, _axis, nil), do: filters

  defp keyset(filters, axis, {%DateTime{} = time, sample_id}) when is_binary(sample_id) do
    t = timestamp(time)
    filters ++ [{"(#{axis} < ? OR (#{axis} = ? AND sample_id < ?))", [t, t, sample_id]}]
  end

  defp timestamp(nil), do: nil

  defp timestamp(%DateTime{} = datetime),
    do: datetime |> DateTime.shift_zone!("Etc/UTC") |> DateTime.to_naive()

  defp limit(opts) do
    case opts[:limit] do
      limit when is_integer(limit) and limit > 0 -> min(limit, 1_000)
      _other -> 100
    end
  end

  defp render(sql, params) do
    params
    |> Enum.with_index(1)
    |> Enum.reverse()
    |> Enum.reduce(sql, fn {param, index}, acc ->
      String.replace(acc, "$#{index}", SQL.literal(param))
    end)
  end
end
