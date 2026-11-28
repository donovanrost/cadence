defmodule Cadence.Control.Replay.Store.TelemetryReads do
  @moduledoc """
  A replay run's telemetry outputs as a chart reads them (#697): one point, one run, scoped by the
  caller's organization **and** mission, so a run id of another tenant reads nothing.

  Three shapes, each one statement: `page/4` (newest first, keyset on `(time, sample_id)`, for the
  raw observations), `window/4` (oldest first, bounded, for the history buckets and value changes) and
  `latest/5` (the newest sample of each point of one spacecraft, for the points list). `:time_axis` is
  `:receipt_time` (default) or `:generation_time` (falling back to receipt time).
  """

  import Ecto.Query

  alias Cadence.Control.Replay.Store.{ReplayRunRow, ReplayTelemetrySampleRow}
  alias Cadence.Replay.Run
  alias Cadence.Repo
  alias Cadence.Telemetry.Sample

  @doc "The run, only when it belongs to this organization and mission."
  @spec fetch_run(binary(), binary(), binary()) ::
          {:ok, Run.t()} | {:error, :replay_run_not_found}
  def fetch_run(organization_id, mission_id, replay_run_id) do
    ReplayRunRow
    |> where(
      [run],
      run.replay_run_id == ^replay_run_id and run.organization_id == ^organization_id and
        run.mission_id == ^mission_id
    )
    |> Repo.one()
    |> case do
      nil -> {:error, :replay_run_not_found}
      row -> {:ok, ReplayRunRow.to_domain(row)}
    end
  end

  @doc "One keyset page, newest first. Options: `:spacecraft_id`, `:from`, `:to`, `:after`, `:limit`."
  @spec page(binary(), binary(), binary(), keyword()) :: [Sample.t()]
  def page(organization_id, mission_id, replay_run_id, opts) do
    axis = Keyword.get(opts, :time_axis, :receipt_time)

    organization_id
    |> scoped(mission_id, replay_run_id, opts)
    |> within(axis, opts[:from], opts[:to])
    |> after_key(axis, opts[:after])
    |> order(axis, :desc)
    |> limit(^(opts[:limit] || 100))
    |> Repo.all()
    |> Enum.map(&ReplayTelemetrySampleRow.to_domain/1)
  end

  @doc "The window's samples, at most `:limit`: oldest first, or newest first with `order: :desc`."
  @spec window(binary(), binary(), binary(), keyword()) :: [Sample.t()]
  def window(organization_id, mission_id, replay_run_id, opts) do
    axis = Keyword.get(opts, :time_axis, :receipt_time)

    organization_id
    |> scoped(mission_id, replay_run_id, opts)
    |> within(axis, opts[:from], opts[:to])
    |> order(axis, Keyword.get(opts, :order, :asc))
    |> limit(^(opts[:limit] || 20_000))
    |> Repo.all()
    |> Enum.map(&ReplayTelemetrySampleRow.to_domain/1)
  end

  @doc "The newest sample of each of `point_ids` of one spacecraft, in one statement."
  @spec latest(binary(), binary(), binary(), binary(), [binary()]) :: [Sample.t()]
  def latest(_org, _mission, _run, _spacecraft, []), do: []

  def latest(organization_id, mission_id, replay_run_id, spacecraft_id, point_ids) do
    ReplayTelemetrySampleRow
    |> where(
      [s],
      s.organization_id == ^organization_id and s.mission_id == ^mission_id and
        s.replay_run_id == ^replay_run_id and s.spacecraft_id == ^spacecraft_id and
        s.point_id in ^point_ids
    )
    |> distinct([s], s.point_id)
    |> order_by([s], asc: s.point_id, desc: s.receipt_time, desc: s.sample_id)
    |> Repo.all()
    |> Enum.map(&ReplayTelemetrySampleRow.to_domain/1)
  end

  defp scoped(organization_id, mission_id, replay_run_id, opts) do
    ReplayTelemetrySampleRow
    |> where(
      [s],
      s.organization_id == ^organization_id and s.mission_id == ^mission_id and
        s.replay_run_id == ^replay_run_id
    )
    |> where_if(:point_id, opts[:point_id])
    |> where_if(:spacecraft_id, opts[:spacecraft_id])
  end

  defp where_if(query, _field, nil), do: query
  defp where_if(query, field, value), do: where(query, [s], field(s, ^field) == ^value)

  defp within(query, axis, from, to) do
    query
    |> then(&if(from, do: bound(&1, axis, :>=, from), else: &1))
    |> then(&if(to, do: bound(&1, axis, :<=, to), else: &1))
  end

  defp bound(query, :generation_time, :>=, v),
    do: where(query, [s], coalesce(s.generation_time, s.receipt_time) >= ^v)

  defp bound(query, :generation_time, :<=, v),
    do: where(query, [s], coalesce(s.generation_time, s.receipt_time) <= ^v)

  defp bound(query, _receipt, :>=, v), do: where(query, [s], s.receipt_time >= ^v)
  defp bound(query, _receipt, :<=, v), do: where(query, [s], s.receipt_time <= ^v)

  defp after_key(query, _axis, nil), do: query

  defp after_key(query, :generation_time, {t, id}) do
    where(
      query,
      [s],
      coalesce(s.generation_time, s.receipt_time) < ^t or
        (coalesce(s.generation_time, s.receipt_time) == ^t and s.sample_id < ^id)
    )
  end

  defp after_key(query, _receipt, {t, id}),
    do: where(query, [s], s.receipt_time < ^t or (s.receipt_time == ^t and s.sample_id < ^id))

  defp order(query, :generation_time, :desc),
    do: order_by(query, [s], desc: coalesce(s.generation_time, s.receipt_time), desc: s.sample_id)

  defp order(query, :generation_time, :asc),
    do: order_by(query, [s], asc: coalesce(s.generation_time, s.receipt_time), asc: s.sample_id)

  defp order(query, _receipt, :desc),
    do: order_by(query, [s], desc: s.receipt_time, desc: s.sample_id)

  defp order(query, _receipt, :asc),
    do: order_by(query, [s], asc: s.receipt_time, asc: s.sample_id)
end
