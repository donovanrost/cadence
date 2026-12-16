defmodule Cadence.Telemetry.Storage.SampleRecords do
  @moduledoc """
  Data-plane persistence boundary for canonical Postgres telemetry samples.

  Consumers receive telemetry domain structs; the Ecto row remains private to
  this store so projections and management-facing resolvers do not depend on
  the physical read-model schema.
  """

  import Ecto.Query

  alias Cadence.MissionRuntime.Engine.Contracts.Sample
  alias Cadence.Platform.Repo
  alias Cadence.Telemetry.Storage.SampleRecords.TelemetrySampleRow

  @spec persist_samples([Sample.t()]) :: :ok | {:error, term()}
  def persist_samples(samples) when is_list(samples) do
    rows = insert_rows(samples)

    case rows do
      [] ->
        :ok

      [_ | _] ->
        case Repo.insert_all(TelemetrySampleRow, rows,
               conflict_target: :sample_id,
               on_conflict: :nothing
             ) do
          {count, _rows} when count <= length(rows) -> :ok
          {count, _rows} -> {:error, {:insert_all_count_mismatch, :telemetry_samples, count}}
        end
    end
  end

  @spec fetch_sample(binary(), binary(), binary()) :: {:ok, Sample.t()} | {:error, :not_found}
  def fetch_sample(organization_id, mission_id, sample_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(sample_id) do
    TelemetrySampleRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.sample_id == ^sample_id
    )
    |> Repo.one()
    |> case do
      %TelemetrySampleRow{} = row -> {:ok, TelemetrySampleRow.to_domain(row)}
      nil -> {:error, :not_found}
    end
  end

  @doc """
  The evidence columns of the samples `sample_ids` of a mission (one query): `%{sample_id, point_id,
  point_name, packet_id, evidence_id, quality_state, raw_value, engineering_value, receipt_time,
  generation_time}`. The values are the stored documents, not decoded.
  """
  @spec evidence_by_ids(binary(), binary(), [binary()]) :: [map()]
  def evidence_by_ids(organization_id, mission_id, sample_ids) do
    from(s in TelemetrySampleRow,
      where:
        s.organization_id == ^organization_id and s.mission_id == ^mission_id and
          s.sample_id in ^sample_ids,
      select: %{
        sample_id: s.sample_id,
        point_id: s.point_id,
        point_name: s.point_name,
        packet_id: s.packet_id,
        evidence_id: s.evidence_id,
        quality_state: s.quality_state,
        raw_value: s.raw_value,
        engineering_value: s.engineering_value,
        receipt_time: s.receipt_time,
        generation_time: s.generation_time
      }
    )
    |> Repo.all()
  end

  @doc "Newest receipt time per spacecraft in a mission (`%{spacecraft_id => DateTime}`)."
  @spec latest_receipts_by_spacecraft(binary(), binary()) :: %{binary() => DateTime.t()}
  def latest_receipts_by_spacecraft(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    TelemetrySampleRow
    |> where([row], row.mission_id == ^mission_id and not is_nil(row.spacecraft_id))
    |> where([row], row.organization_id == ^organization_id or is_nil(row.organization_id))
    |> group_by([row], row.spacecraft_id)
    |> select([row], {row.spacecraft_id, max(row.receipt_time)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "Newest receipt time per point of one spacecraft (`%{point_id => DateTime}`)."
  @spec latest_receipts_by_point(binary(), binary(), binary()) :: %{binary() => DateTime.t()}
  def latest_receipts_by_point(organization_id, mission_id, spacecraft_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(spacecraft_id) do
    TelemetrySampleRow
    |> where([row], row.mission_id == ^mission_id and row.spacecraft_id == ^spacecraft_id)
    |> where([row], row.organization_id == ^organization_id or is_nil(row.organization_id))
    |> group_by([row], row.point_id)
    |> select([row], {row.point_id, max(row.receipt_time)})
    |> Repo.all()
    |> Map.new()
  end

  @doc "The newest stored sample per point for one spacecraft (`PointLatest`, M23)."
  @spec latest_by_point(binary(), binary(), binary(), [binary()]) :: [Sample.t()]
  def latest_by_point(organization_id, mission_id, spacecraft_id, point_ids)
      when is_binary(mission_id) and is_binary(spacecraft_id) and is_list(point_ids) do
    TelemetrySampleRow
    |> where([row], row.mission_id == ^mission_id and row.spacecraft_id == ^spacecraft_id)
    |> where([row], row.organization_id == ^organization_id or is_nil(row.organization_id))
    |> where([row], row.point_id in ^point_ids)
    |> distinct([row], row.point_id)
    |> order_by([row], asc: row.point_id, desc: row.receipt_time)
    |> Repo.all()
    |> Enum.map(&TelemetrySampleRow.to_domain/1)
  end

  @spec list_samples(binary(), keyword()) :: [Sample.t()]
  def list_samples(mission_id, opts \\ []) when is_binary(mission_id) and is_list(opts) do
    TelemetrySampleRow
    |> where([row], row.mission_id == ^mission_id)
    |> maybe_filter(:organization_id, Keyword.get(opts, :organization_id))
    |> maybe_filter(:spacecraft_id, Keyword.get(opts, :spacecraft_id))
    |> maybe_filter(:point_id, Keyword.get(opts, :point_id))
    |> maybe_filter(:evidence_id, Keyword.get(opts, :evidence_id))
    |> maybe_filter_in(:evidence_id, Keyword.get(opts, :evidence_ids))
    |> maybe_filter_from_receipt_time(Keyword.get(opts, :from_receipt_time))
    |> maybe_filter_to_receipt_time(Keyword.get(opts, :to_receipt_time))
    |> maybe_filter_from_observed_at(Keyword.get(opts, :from_observed_at))
    |> maybe_filter_to_observed_at(Keyword.get(opts, :to_observed_at))
    |> maybe_order(Keyword.get(opts, :order), Keyword.get(opts, :time_axis))
    |> maybe_limit(Keyword.get(opts, :limit))
    |> Repo.all()
    |> Enum.map(&TelemetrySampleRow.to_domain/1)
  end

  @doc """
  One keyset page of a point's physical samples, newest first (#695): `:time_axis`
  (`:receipt_time`, the default, or `:generation_time`, falling back to receipt time), `:from` / `:to`
  on that axis, `:validity_states` (strings; a row with none recorded counts as `canonical`),
  `:after` (`{time, sample_id}`, the last row of the previous page) and `:limit`. The page is the
  query: nothing loads the window.
  """
  @spec page_samples(binary(), keyword()) :: [Sample.t()]
  def page_samples(mission_id, opts) when is_binary(mission_id) and is_list(opts) do
    axis = Keyword.get(opts, :time_axis, :receipt_time)

    TelemetrySampleRow
    |> where([row], row.mission_id == ^mission_id)
    |> maybe_filter(:organization_id, Keyword.get(opts, :organization_id))
    |> maybe_filter(:spacecraft_id, Keyword.get(opts, :spacecraft_id))
    |> maybe_filter(:point_id, Keyword.get(opts, :point_id))
    |> page_window(axis, Keyword.get(opts, :from), Keyword.get(opts, :to))
    |> page_validity(Keyword.get(opts, :validity_states))
    |> page_after(axis, Keyword.get(opts, :after))
    |> page_order(axis)
    |> maybe_limit(Keyword.get(opts, :limit))
    |> Repo.all()
    |> Enum.map(&TelemetrySampleRow.to_domain/1)
  end

  defp page_window(query, axis, from, to) do
    query
    |> then(&if(from, do: where_axis(&1, axis, :>=, from), else: &1))
    |> then(&if(to, do: where_axis(&1, axis, :<=, to), else: &1))
  end

  defp where_axis(query, :generation_time, :>=, value),
    do: where(query, [row], coalesce(row.generation_time, row.receipt_time) >= ^value)

  defp where_axis(query, :generation_time, :<=, value),
    do: where(query, [row], coalesce(row.generation_time, row.receipt_time) <= ^value)

  defp where_axis(query, _receipt, :>=, value),
    do: where(query, [row], row.receipt_time >= ^value)

  defp where_axis(query, _receipt, :<=, value),
    do: where(query, [row], row.receipt_time <= ^value)

  defp page_validity(query, nil), do: query

  defp page_validity(query, states) when is_list(states) do
    where(
      query,
      [row],
      fragment(
        "coalesce(?#>>'{storage,validity_state}', 'canonical') = ANY(?)",
        row.provenance,
        ^states
      )
    )
  end

  defp page_after(query, _axis, nil), do: query

  defp page_after(query, :generation_time, {time, id}) do
    where(
      query,
      [row],
      coalesce(row.generation_time, row.receipt_time) < ^time or
        (coalesce(row.generation_time, row.receipt_time) == ^time and row.sample_id < ^id)
    )
  end

  defp page_after(query, _receipt, {time, id}) do
    where(
      query,
      [row],
      row.receipt_time < ^time or (row.receipt_time == ^time and row.sample_id < ^id)
    )
  end

  defp page_order(query, :generation_time),
    do:
      order_by(query, [row],
        desc: coalesce(row.generation_time, row.receipt_time),
        desc: row.sample_id
      )

  defp page_order(query, _receipt),
    do: order_by(query, [row], desc: row.receipt_time, desc: row.sample_id)

  @spec reset() :: :ok
  def reset do
    _ = Repo.delete_all(TelemetrySampleRow)
    :ok
  end

  defp insert_rows(samples) do
    inserted_at = DateTime.utc_now()
    Enum.map(samples, &TelemetrySampleRow.insert_attrs(&1, inserted_at))
  end

  defp maybe_filter(query, _field, nil), do: query

  defp maybe_filter(query, field, value) do
    where(query, [row], field(row, ^field) == ^value)
  end

  defp maybe_filter_in(query, _field, nil), do: query
  defp maybe_filter_in(query, _field, []), do: where(query, false)

  defp maybe_filter_in(query, field, values) when is_list(values) do
    where(query, [row], field(row, ^field) in ^values)
  end

  defp maybe_filter_from_receipt_time(query, nil), do: query

  defp maybe_filter_from_receipt_time(query, %DateTime{} = value),
    do: where(query, [row], row.receipt_time >= ^value)

  defp maybe_filter_to_receipt_time(query, nil), do: query

  defp maybe_filter_to_receipt_time(query, %DateTime{} = value),
    do: where(query, [row], row.receipt_time <= ^value)

  defp maybe_filter_from_observed_at(query, nil), do: query

  defp maybe_filter_from_observed_at(query, %DateTime{} = value),
    do: where(query, [row], coalesce(row.generation_time, row.receipt_time) >= ^value)

  defp maybe_filter_to_observed_at(query, nil), do: query

  defp maybe_filter_to_observed_at(query, %DateTime{} = value),
    do: where(query, [row], coalesce(row.generation_time, row.receipt_time) <= ^value)

  defp maybe_order(query, :asc, axis) when axis in [:generation_time, "generation_time"],
    do:
      order_by(query, [row],
        asc: coalesce(row.generation_time, row.receipt_time),
        asc: row.receipt_time,
        asc: row.sample_id
      )

  defp maybe_order(query, _order, axis) when axis in [:generation_time, "generation_time"],
    do:
      order_by(query, [row],
        desc: coalesce(row.generation_time, row.receipt_time),
        desc: row.receipt_time,
        desc: row.sample_id
      )

  defp maybe_order(query, :receipt_asc, _axis),
    do: order_by(query, [row], asc: row.receipt_time, asc: row.sample_id)

  defp maybe_order(query, :receipt_desc, _axis),
    do: order_by(query, [row], desc: row.receipt_time, desc: row.sample_id)

  defp maybe_order(query, :evidence_point, _axis),
    do: order_by(query, [row], asc: row.evidence_id, asc: row.point_id, asc: row.sample_id)

  defp maybe_order(query, :asc, _axis),
    do: order_by(query, [row], asc: row.receipt_time, asc: row.sample_id)

  defp maybe_order(query, order, _axis) when order in [:desc, nil],
    do: order_by(query, [row], desc: row.receipt_time, desc: row.sample_id)

  defp maybe_order(query, _order, _axis), do: query

  defp maybe_limit(query, limit) when is_integer(limit) and limit > 0, do: limit(query, ^limit)
  defp maybe_limit(query, _limit), do: query
end
