defmodule Cadence.Platform.OperationalEvents.EventQuery do
  @moduledoc false

  import Ecto.Query

  alias Cadence.Platform.OperationalEvents.Contracts.Event
  alias Cadence.Platform.OperationalEvents.EventRow, as: OperationalEventRow
  alias Cadence.Platform.Repo

  @spec fetch_event(binary()) :: {:ok, Event.t()} | {:error, :not_found}
  def fetch_event(event_id) when is_binary(event_id) do
    case Repo.get(OperationalEventRow, event_id) do
      nil -> {:error, :not_found}
      %OperationalEventRow{} = row -> {:ok, OperationalEventRow.to_domain(row)}
    end
  end

  @spec fetch_event(binary(), binary(), binary()) :: {:ok, Event.t()} | {:error, :not_found}
  def fetch_event(organization_id, mission_id, event_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(event_id) do
    case Repo.get_by(OperationalEventRow,
           organization_id: organization_id,
           mission_id: mission_id,
           event_id: event_id
         ) do
      nil -> {:error, :not_found}
      %OperationalEventRow{} = row -> {:ok, OperationalEventRow.to_domain(row)}
    end
  end

  @doc false
  @spec list_all_events(binary()) :: [Event.t()]
  def list_all_events(mission_id) when is_binary(mission_id) do
    OperationalEventRow
    |> where([row], row.mission_id == ^mission_id)
    |> Repo.all()
    |> OperationalEventRow.to_domain_all()
  end

  @doc """
  Lists a mission's events (scoped to `organization_id` when given), newest first by default.

  Options: `:limit` (100, or `:all`), `:order`, `:time_axis`, `:cursor`, `:category`, `:kind`, `:severity`,
  `:subject_kind`, `:subject_id`, `:source_record_kind`, `:source_record_id`, `:replay_run_id`,
  `:from_occurred_at`, `:to_occurred_at`, `:exclude_kinds_like` (SQL patterns), `:where` (an
  `Ecto.Query.dynamic/2` over the row, for a reader whose predicate is its own: the Timeline's console
  kind and spacecraft, evaluated before the rows are read) and `select: :envelope` (omit the metadata
  document).
  """
  @spec list_events(binary(), keyword()) :: [Event.t()]
  def list_events(mission_id, opts \\ []) when is_binary(mission_id) and is_list(opts) do
    run(nil, mission_id, opts)
  end

  @spec list_events(binary(), binary() | [binary()], keyword()) :: [Event.t()]
  def list_events(organization_id, mission_id, opts)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    run(organization_id, mission_id, opts)
  end

  # Several missions at once (`mission_ids`), each event carrying its `mission_id`: the
  # organization audit's one read. `limit: :all` takes no limit.
  def list_events(organization_id, mission_ids, opts)
      when is_binary(organization_id) and is_list(mission_ids) and is_list(opts) do
    run(organization_id, mission_ids, opts)
  end

  defp run(organization_id, mission_id, opts) do
    organization_id
    |> statement(mission_id, opts)
    |> Repo.all()
    |> OperationalEventRow.to_domain_all()
  end

  @doc """
  The query plan Postgres runs for `list_events/3` with the same options (`EXPLAIN ANALYZE`, as a
  map), for the plan tests that hold the index probes.
  """
  @spec explain_events(binary(), binary(), keyword()) :: [map()]
  def explain_events(organization_id, mission_id, opts) do
    Repo.explain(:all, statement(organization_id, mission_id, opts),
      analyze: true,
      buffers: true,
      format: :map
    )
  end

  defp statement(organization_id, mission_id, opts) do
    limit = Keyword.get(opts, :limit, 100)
    order = Keyword.get(opts, :order, :desc)
    axis = Keyword.get(opts, :time_axis)

    organization_id
    |> filtered(mission_id, opts)
    |> maybe_probe(Keyword.get(opts, :spacecraft_probe), order, axis, limit)
    |> order_by_direction(order, axis)
    |> maybe_limit(limit)
    |> maybe_select_envelope(Keyword.get(opts, :select))
  end

  defp maybe_limit(query, :all), do: query
  defp maybe_limit(query, limit), do: limit(query, ^limit)

  defp filtered(organization_id, mission_id, opts) do
    OperationalEventRow
    |> in_missions(mission_id)
    |> maybe_filter_equals(:organization_id, organization_id)
    |> maybe_filter_atoms(:category, Keyword.get(opts, :category))
    |> maybe_filter_atoms(:kind, Keyword.get(opts, :kind))
    |> maybe_exclude_kinds_like(Keyword.get(opts, :exclude_kinds_like))
    |> maybe_where(Keyword.get(opts, :where))
    |> maybe_filter_atoms(:severity, Keyword.get(opts, :severity))
    |> maybe_filter_equals(
      :subject_kind,
      normalize_optional_filter(Keyword.get(opts, :subject_kind))
    )
    |> maybe_filter_equals(:subject_id, Keyword.get(opts, :subject_id))
    |> maybe_filter_equals(
      :source_record_kind,
      normalize_optional_filter(Keyword.get(opts, :source_record_kind))
    )
    |> maybe_filter_equals(:source_record_id, Keyword.get(opts, :source_record_id))
    |> maybe_filter_replay_run_id(Keyword.get(opts, :replay_run_id))
    |> maybe_filter_time_range(opts)
    |> maybe_filter_timeline_cursor(Keyword.get(opts, :cursor), Keyword.get(opts, :time_axis))
  end

  # `spacecraft_probe: {spacecraft_ids, source_endpoint_refs}`: the events stamped with one of the
  # spacecraft, or stamped with none and naming one of the endpoints (R87, QA-4502). Each spacecraft
  # and each endpoint is its own ordered index probe of `limit` rows over the other filters; the
  # page is the first `limit` of their union, so a quiet craft in a busy window reads its own
  # events, and a busy one reads `limit` of them, not all.
  defp in_missions(query, mission_ids) when is_list(mission_ids),
    do: where(query, [row], row.mission_id in ^mission_ids)

  defp in_missions(query, mission_id), do: where(query, [row], row.mission_id == ^mission_id)

  defp maybe_probe(query, nil, _order, _axis, _limit), do: query

  defp maybe_probe(query, {spacecraft_ids, endpoint_refs}, order, axis, limit) do
    branch = fn restricted ->
      restricted
      |> order_by_direction(order, axis)
      |> limit(^limit)
      |> select([row], %{event_id: row.event_id})
      |> subquery()
      |> select([top], top.event_id)
    end

    own =
      for id <- spacecraft_ids, do: branch.(where(query, [row], row.stamped_spacecraft_id == ^id))

    endpoints =
      for ref <- endpoint_refs,
          do:
            branch.(
              where(
                query,
                [row],
                is_nil(row.stamped_spacecraft_id) and row.stamped_endpoint_ref == ^ref
              )
            )

    # Endpoints a document lists (no order from an index on them): the rows of those endpoints only,
    # and not those the probes above found by their one endpoint.
    listed =
      if endpoint_refs == [],
        do: [],
        else: [
          branch.(
            where(
              query,
              [row],
              is_nil(row.stamped_spacecraft_id) and
                fragment(
                  "? \\?| ?",
                  row.stamped_endpoint_refs,
                  type(^endpoint_refs, {:array, :string})
                ) and
                not coalesce(
                  row.stamped_endpoint_ref in type(^endpoint_refs, {:array, :string}),
                  false
                )
            )
          )
        ]

    case own ++ endpoints ++ listed do
      [] ->
        where(query, [_row], false)

      [first | rest] ->
        candidates = Enum.reduce(rest, first, &union_all(&2, ^&1))
        where(query, [row], row.event_id in subquery(candidates))
    end
  end

  defp maybe_filter_time_range(query, opts) do
    query
    |> maybe_filter_from_occurred_at(
      Keyword.get(opts, :from_occurred_at),
      Keyword.get(opts, :time_axis)
    )
    |> maybe_filter_to_occurred_at(
      Keyword.get(opts, :to_occurred_at),
      Keyword.get(opts, :time_axis)
    )
  end

  defp maybe_filter_from_occurred_at(query, %DateTime{} = from, :effective),
    do: where(query, [row], row.timeline_at >= ^from)

  defp maybe_filter_from_occurred_at(query, from, _axis),
    do: maybe_filter_from_occurred_at(query, from)

  defp maybe_filter_to_occurred_at(query, %DateTime{} = to, :effective),
    do: where(query, [row], row.timeline_at < ^to)

  defp maybe_filter_to_occurred_at(query, to, _axis),
    do: maybe_filter_to_occurred_at(query, to)

  defp maybe_filter_timeline_cursor(
         query,
         %{occurred_at: %DateTime{} = at, mission_event_id: id},
         :effective
       )
       when is_binary(id) do
    where(
      query,
      [row],
      row.timeline_at < ^at or
        (row.timeline_at == ^at and
           fragment("('mission_event:' || ?) COLLATE \"C\"", row.event_id) < ^id)
    )
  end

  defp maybe_filter_timeline_cursor(query, _cursor, _axis), do: query

  defp maybe_filter_from_occurred_at(query, %DateTime{} = from) do
    where(query, [row], row.occurred_at >= ^from)
  end

  defp maybe_filter_from_occurred_at(query, _from), do: query

  defp maybe_filter_to_occurred_at(query, %DateTime{} = to) do
    where(query, [row], row.occurred_at < ^to)
  end

  defp maybe_filter_to_occurred_at(query, _to), do: query

  # Rows whose kind matches none of `patterns` (SQL `LIKE` patterns): a reader skips the rows it
  # treats as housekeeping before they are read, not after (the timeline's default page would
  # otherwise read ~92% of its rows only to drop them).
  defp maybe_exclude_kinds_like(query, nil), do: query
  defp maybe_exclude_kinds_like(query, []), do: query

  defp maybe_exclude_kinds_like(query, patterns) when is_list(patterns) do
    Enum.reduce(patterns, query, fn pattern, acc ->
      where(acc, [row], not like(row.kind, ^pattern))
    end)
  end

  defp maybe_where(query, nil), do: query
  defp maybe_where(query, predicate), do: where(query, ^predicate)

  defp maybe_select_envelope(query, :envelope) do
    # Some metadata documents are large (an activation's can hold a whole compiled model); a
    # reader that only needs the envelope and payload skips it.
    fields = OperationalEventRow.__schema__(:fields) -- [:metadata_document]
    select(query, [row], struct(row, ^fields))
  end

  defp maybe_select_envelope(query, _select), do: query

  defp maybe_filter_atoms(query, _field, nil), do: query

  defp maybe_filter_atoms(query, field, values) do
    normalized_values =
      values
      |> List.wrap()
      |> Enum.map(&normalize_filter_value/1)

    where(query, [row], field(row, ^field) in ^normalized_values)
  end

  defp maybe_filter_equals(query, _field, nil), do: query

  defp maybe_filter_equals(query, field, values) when is_list(values) do
    normalized_values = Enum.map(values, &normalize_filter_value/1)
    where(query, [row], field(row, ^field) in ^normalized_values)
  end

  defp maybe_filter_equals(query, field, value) when is_binary(value) do
    where(query, [row], field(row, ^field) == ^value)
  end

  defp maybe_filter_replay_run_id(query, :none),
    do: where(query, [row], is_nil(row.replay_run_id))

  defp maybe_filter_replay_run_id(query, replay_run_id),
    do: maybe_filter_equals(query, :replay_run_id, replay_run_id)

  defp order_by_direction(query, order, :effective) when order in [:asc, "asc"],
    do:
      order_by(query, [row],
        asc: row.timeline_at,
        asc: fragment("? COLLATE \"C\"", row.event_id)
      )

  defp order_by_direction(query, _order, :effective),
    do:
      order_by(query, [row],
        desc: row.timeline_at,
        desc: fragment("? COLLATE \"C\"", row.event_id)
      )

  defp order_by_direction(query, order, _axis), do: order_by_direction(query, order)

  defp order_by_direction(query, :asc) do
    order_by(query, [row], asc: row.occurred_at, asc: row.event_id)
  end

  defp order_by_direction(query, "asc"), do: order_by_direction(query, :asc)

  defp order_by_direction(query, _order) do
    order_by(query, [row], desc: row.occurred_at, desc: row.event_id)
  end

  defp normalize_optional_filter(nil), do: nil
  defp normalize_optional_filter(values) when is_list(values), do: values
  defp normalize_optional_filter(value), do: normalize_filter_value(value)

  defp normalize_filter_value(value) when is_atom(value), do: Atom.to_string(value)
  defp normalize_filter_value(value) when is_binary(value), do: value
end
