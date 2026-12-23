defmodule Cadence.Contacts.ContactViews.PassResultsQueries do
  @moduledoc "Span queries over pass results for pass review (S9). Scoped by org and mission."

  import Ecto.Query

  alias Cadence.Contacts.Settlement.PassResults.Row
  alias Cadence.Platform.Repo

  @max_limit 200

  @doc """
  One page of the rows in `[from, to)` by planned AOS, filtered, newest first, keyed on
  `(planned_aos desc, provider_reservation_id asc)`: `filters.after` is the `{planned_aos, id}`
  of the last row of the page before, so a page reads its own rows and never the ones it skips
  (QA-4002). Returns `{rows, more?, totals}`; `totals` (`%{total, disputable}`) is counted on the
  first page only (`filters.after` absent), `nil` after it: the caller carries it in the cursor.
  """
  @spec rows(binary(), binary(), DateTime.t(), DateTime.t(), map()) ::
          {[Row.t()], boolean(), %{total: non_neg_integer(), disputable: non_neg_integer()} | nil}
  def rows(organization_id, mission_id, from, to, filters) do
    query = filtered(span(organization_id, mission_id, from, to), filters)
    limit = filters |> Map.get(:limit, 50) |> min(@max_limit) |> max(1)
    after_key = Map.get(filters, :after)

    page =
      query
      |> after_row(after_key)
      |> order_by([r], desc: r.planned_aos, asc: r.provider_reservation_id)
      |> limit(^(limit + 1))
      |> Repo.all()

    {Enum.take(page, limit), length(page) > limit, if(is_nil(after_key), do: totals(query))}
  end

  defp after_row(query, nil), do: query

  defp after_row(query, {aos, id}) do
    where(
      query,
      [r],
      r.planned_aos < ^aos or (r.planned_aos == ^aos and r.provider_reservation_id > ^id)
    )
  end

  defp totals(query) do
    query
    |> select([r], %{
      total: count(r.provider_reservation_id),
      disputable: filter(count(r.provider_reservation_id), r.disputable)
    })
    |> Repo.one()
  end

  @doc """
  Counts by outcome, by owner, by station, by cause and by UTC day, plus booking plans, the
  providers and the volume totals, of one span: one statement grouped on everything any of them
  needs, folded here, so the span is read once and not once per aggregate (QA-2217).
  """
  @spec aggregate(binary(), binary(), DateTime.t(), DateTime.t(), binary() | nil) :: map()
  def aggregate(organization_id, mission_id, from, to, plan) do
    groups =
      organization_id
      |> span(mission_id, from, to)
      |> filtered(%{plan: plan})
      |> group_by([r], [
        r.outcome,
        r.owner,
        r.cause,
        r.cause_source,
        r.ground_station_ref,
        r.provider_id,
        r.contact_plan_id,
        r.contact_plan_version,
        fragment("date_trunc('day', ?)::date", r.planned_aos)
      ])
      |> select([r], %{
        outcome: r.outcome,
        owner: r.owner,
        cause: r.cause,
        cause_source: r.cause_source,
        ground_station_ref: r.ground_station_ref,
        provider_id: r.provider_id,
        plan_id: r.contact_plan_id,
        plan_version: r.contact_plan_version,
        day: fragment("date_trunc('day', ?)::date", r.planned_aos),
        count: count(r.provider_reservation_id),
        planned_seconds: sum(r.planned_seconds),
        flown_seconds: sum(r.flown_seconds),
        provider_bytes: type(fragment("sum(?)", r.provider_bytes), :integer),
        provider_frames: type(fragment("sum(?)", r.provider_frames), :integer),
        received_bytes: type(fragment("sum(?)", r.received_bytes), :integer),
        received_frames: type(fragment("sum(?)", r.received_frames), :integer),
        provider_reported_passes: count(r.provider_bytes),
        received_known_passes: count(r.received_bytes)
      })
      |> Repo.all()

    %{
      outcomes: counted(groups, [:outcome]),
      owners: counted(groups, [:outcome, :owner]),
      stations: stations(groups),
      causes: counted(groups, [:cause, :cause_source, :owner, :outcome]),
      days: days(groups),
      plans:
        groups
        |> Enum.reject(&is_nil(&1.plan_id))
        |> Enum.map(&%{id: &1.plan_id, version: &1.plan_version})
        |> Enum.uniq()
        |> Enum.sort_by(&{&1.id, &1.version}),
      provider_ids: groups |> Enum.map(& &1.provider_id) |> Enum.uniq(),
      volume: volume(groups)
    }
  end

  # `[{%{key => value}, count}]` per distinct combination of `keys`.
  defp counted(groups, keys) do
    groups
    |> Enum.group_by(&Map.take(&1, keys))
    |> Enum.map(fn {key, rows} -> {key, total(rows, :count)} end)
  end

  defp stations(groups) do
    groups
    |> Enum.group_by(&{&1.ground_station_ref, &1.provider_id, &1.outcome})
    |> Enum.map(fn {{ref, provider_id, outcome}, rows} ->
      %{
        ground_station_ref: ref,
        provider_id: provider_id,
        outcome: outcome,
        count: total(rows, :count),
        planned_seconds: nullable_total(rows, :planned_seconds),
        flown_seconds: nullable_total(rows, :flown_seconds)
      }
    end)
  end

  defp days(groups) do
    groups
    |> Enum.group_by(&{&1.day, &1.outcome, &1.cause, &1.ground_station_ref})
    |> Enum.map(fn {{day, outcome, cause, station}, rows} ->
      %{day: day, outcome: outcome, cause: cause, station: station, count: total(rows, :count)}
    end)
  end

  # Span totals for "Downlink: received vs provider-reported". The counts say how many passes
  # contributed each figure, since unknown volumes are null, not 0.
  defp volume(groups) do
    %{
      provider_bytes: nullable_total(groups, :provider_bytes),
      provider_frames: nullable_total(groups, :provider_frames),
      received_bytes: nullable_total(groups, :received_bytes),
      received_frames: nullable_total(groups, :received_frames),
      provider_reported_passes: total(groups, :provider_reported_passes),
      received_known_passes: total(groups, :received_known_passes)
    }
  end

  defp total(rows, key), do: rows |> Enum.map(&Map.fetch!(&1, key)) |> Enum.sum()

  # SQL's `sum`: null when no row had a value.
  defp nullable_total(rows, key) do
    case rows |> Enum.map(&Map.fetch!(&1, key)) |> Enum.reject(&is_nil/1) do
      [] -> nil
      values -> Enum.sum(values)
    end
  end

  defp span(organization_id, mission_id, from, to) do
    from(r in Row,
      where:
        r.organization_id == ^organization_id and r.mission_id == ^mission_id and
          r.planned_aos >= ^from and r.planned_aos < ^to
    )
  end

  defp filtered(query, filters) do
    Enum.reduce(filters, query, fn
      {:outcome, [_ | _] = outcomes}, q ->
        where(q, [r], r.outcome in ^outcomes)

      {:station, station}, q when is_binary(station) ->
        where(q, [r], r.ground_station_ref == ^station)

      {:spacecraft_id, id}, q when is_binary(id) ->
        where(q, [r], r.spacecraft_id == ^id)

      {:plan, plan}, q when is_binary(plan) ->
        where(q, [r], r.contact_plan_id == ^plan)

      _other, q ->
        q
    end)
  end

  @doc """
  Per provider: last report time and pending reports, for K3's freshness panel. Only the providers
  of the span (`provider_ids`) and those that owe reports (QA-2217): the last report of each is
  its newest `provider_reported_at` (`contact_pass_results_reported_idx`), the pending ones are
  the partial index of that outcome, so neither reads the mission's results.
  """
  @spec freshness(String.t(), String.t(), [String.t()]) :: [map()]
  def freshness(organization_id, mission_id, provider_ids) do
    pending =
      Row
      |> where([r], r.organization_id == ^organization_id and r.mission_id == ^mission_id)
      |> where([r], r.outcome == "pending_report")
      |> group_by([r], r.provider_id)
      |> select([r], %{
        provider_id: r.provider_id,
        pending_reports: count(r.provider_reservation_id),
        oldest_pending_los: min(r.planned_los)
      })
      |> Repo.all()
      |> Map.new(&{&1.provider_id, &1})

    ids = Enum.uniq(provider_ids ++ Map.keys(pending))

    organization_id
    |> last_reports(mission_id, ids)
    |> Enum.map(fn %{provider_id: id, last_report_at: at} ->
      pending
      |> Map.get(id, %{pending_reports: 0, oldest_pending_los: nil})
      |> Map.merge(%{provider_id: id, last_report_at: at})
    end)
  end

  defp last_reports(_organization_id, _mission_id, []), do: []

  defp last_reports(organization_id, mission_id, provider_ids) do
    latest =
      from(r in Row,
        where:
          r.organization_id == ^organization_id and r.mission_id == ^mission_id and
            r.provider_id == parent_as(:provider).id,
        select: %{at: max(r.provider_reported_at)}
      )

    from(p in fragment("SELECT unnest(?::varchar[]) AS id", ^provider_ids),
      as: :provider,
      left_lateral_join: l in subquery(latest),
      on: true,
      select: %{provider_id: p.id, last_report_at: l.at}
    )
    |> Repo.all()
  end
end
