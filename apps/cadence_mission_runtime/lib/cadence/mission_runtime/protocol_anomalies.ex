defmodule Cadence.MissionRuntime.ProtocolAnomalies do
  @moduledoc """
  The mission's protocol anomalies for operators (#1211): frames and packets the protocol layer
  refused or couldn't make sense of, and, from the relay hand-off (#1078 E1b), the packets a relay
  carried for an origin craft that were refused (`relay_origin_unavailable`, `relay_origin_archived`,
  `relay_origin_unroutable`).

  Two reads, none per spacecraft (500 is the floor): `list/3` (one newest-first page) and
  `summary/3` (findings grouped by kind and cause). The refusals still open now, which need the
  craft's telemetry receipts, are `Cadence.Telemetry.RelayRefusalAttention.OpenRefusals`. Names
  (spacecraft name + SCID, endpoint label) come from the fleet directory, resolved once per read for
  the ids it shows, never per row. The wire carries keys; the words are the console's.
  """

  import Ecto.Query

  alias Cadence.MissionRuntime.ProtocolAnomalyNames
  alias Cadence.Platform.Repo

  @default_limit 100
  @max_limit 200
  @default_window_s 24 * 3600

  # What an anomaly's metadata may say on the wire, per kind: an allowlist, so the console never
  # depends on (or leaks) whatever a writer puts there.
  @detail_keys %{
    "relay_origin_unavailable" =>
      ~w(origin_spacecraft_id origin_endpoint_id packets attempts waited_ms window_ms reason cause),
    "relay_origin_unroutable" => ~w(origin_spacecraft_id origin_endpoint_id packets),
    "relay_origin_archived" => ~w(origin_spacecraft_id origin_endpoint_id packets),
    "scid_mismatch" => ~w(expected_scid observed_scid)
  }

  @doc """
  The relay-origin refusals since `since`, grouped per (spacecraft, relay endpoint): how many, the
  first and last, and the latest cause. One grouped query, however many spacecraft; the open
  refusals of an attention item are derived from it by `Cadence.Telemetry.RelayRefusalAttention`.
  """
  @spec relay_refusals(binary(), binary(), DateTime.t()) :: [map()]
  def relay_refusals(organization_id, mission_id, %DateTime{} = since) do
    Repo.all(
      from(a in "protocol_anomalies",
        prefix: "mission_runtime",
        where:
          a.organization_id == ^organization_id and a.mission_id == ^mission_id and
            a.anomaly_kind == "relay_origin_unavailable" and not is_nil(a.spacecraft_id) and
            a.recorded_at >= type(^since, :utc_datetime_usec),
        group_by: [a.spacecraft_id, a.source_endpoint_ref],
        select: %{
          spacecraft_id: a.spacecraft_id,
          relay_endpoint_id: a.source_endpoint_ref,
          refusals: count(a.anomaly_id),
          since: type(min(a.recorded_at), :utc_datetime_usec),
          last_refused_at: type(max(a.recorded_at), :utc_datetime_usec),
          cause:
            fragment(
              "(array_agg(coalesce(?->>'cause', ?->>'reason') ORDER BY ? DESC))[1]",
              a.metadata,
              a.metadata,
              a.recorded_at
            )
        }
      )
    )
  end

  @doc """
  One page, newest first. Filters: `:kinds` (strings from `ProtocolAnomaly.kinds/0`),
  `:spacecraft_id`, `:source_endpoint_id`, `:from`, `:to` (default: the last 24 h), `:limit`
  (1 to #{@max_limit}, default #{@default_limit}), `:cursor` (a previous page's `next_cursor`).
  """
  @spec list(binary(), binary(), map()) :: {:ok, map()} | {:error, :invalid_cursor}
  def list(organization_id, mission_id, filters) do
    limit = page_size(filters[:limit])

    with {:ok, after_key} <- decode_cursor(filters[:cursor]) do
      rows =
        organization_id
        |> window(mission_id, filters)
        |> apply_filters(filters)
        |> after_key(after_key)
        |> order_by([a], desc: a.recorded_at, desc: a.anomaly_id)
        |> limit(^(limit + 1))
        |> select([a], %{
          id: a.anomaly_id,
          kind: a.anomaly_kind,
          recorded_at: type(a.recorded_at, :utc_datetime_usec),
          evidence_id: a.evidence_id,
          spacecraft_id: a.spacecraft_id,
          source_endpoint_id: a.source_endpoint_ref,
          scid: a.scid,
          vcid: a.vcid,
          map_id: a.map_id,
          frame_seq: a.frame_seq,
          metadata: a.metadata
        })
        |> Repo.all()

      {page, more?} =
        if length(rows) > limit, do: {Enum.take(rows, limit), true}, else: {rows, false}

      names = names(organization_id, mission_id, page)

      {:ok,
       %{
         anomalies: Enum.map(page, &anomaly(&1, names)),
         next_cursor: if(more?, do: page |> List.last() |> encode_cursor())
       }}
    end
  end

  @doc """
  Findings grouped by kind and cause over a window (`:from`, `:to`, default the last 24 h):
  `{kind, cause, anomalies, spacecraft_count, spacecraft, source_endpoints, first_seen,
  last_seen}`, at most `#{20}` spacecraft and endpoints named per group. One grouped query, however
  many spacecraft.
  """
  @spec summary(binary(), binary(), map()) :: %{
          from: DateTime.t(),
          to: DateTime.t(),
          groups: [map()]
        }
  def summary(organization_id, mission_id, filters) do
    {from, to} = bounds(filters)

    groups =
      from(a in "protocol_anomalies",
        prefix: "mission_runtime",
        where:
          a.organization_id == ^organization_id and a.mission_id == ^mission_id and
            a.recorded_at >= type(^from, :utc_datetime_usec) and
            a.recorded_at <= type(^to, :utc_datetime_usec),
        group_by: [
          a.anomaly_kind,
          fragment("coalesce(?->>'cause', ?->>'reason')", a.metadata, a.metadata)
        ],
        select: %{
          kind: a.anomaly_kind,
          cause: fragment("coalesce(?->>'cause', ?->>'reason')", a.metadata, a.metadata),
          anomalies: count(a.anomaly_id),
          spacecraft_count: fragment("count(DISTINCT ?)", a.spacecraft_id),
          spacecraft_ids:
            fragment(
              "(array_agg(DISTINCT ?) FILTER (WHERE ? IS NOT NULL))[1:20]",
              a.spacecraft_id,
              a.spacecraft_id
            ),
          endpoint_ids:
            fragment(
              "(array_agg(DISTINCT ?) FILTER (WHERE ? IS NOT NULL))[1:20]",
              a.source_endpoint_ref,
              a.source_endpoint_ref
            ),
          first_seen: type(min(a.recorded_at), :utc_datetime_usec),
          last_seen: type(max(a.recorded_at), :utc_datetime_usec)
        },
        order_by: [desc: max(a.recorded_at), asc: a.anomaly_kind]
      )
      |> Repo.all()

    names =
      ProtocolAnomalyNames.load(
        organization_id,
        mission_id,
        Enum.flat_map(groups, &(&1.spacecraft_ids || [])),
        Enum.flat_map(groups, &(&1.endpoint_ids || []))
      )

    %{from: from, to: to, groups: Enum.map(groups, &group(&1, names))}
  end

  @doc "The window of a read: `{from, to}` from its filters, defaulting to the last 24 h."
  @spec bounds(map()) :: {DateTime.t(), DateTime.t()}
  def bounds(filters) do
    to = filters[:to] || DateTime.utc_now()
    {filters[:from] || DateTime.add(to, -@default_window_s, :second), to}
  end

  defp names(organization_id, mission_id, page) do
    ProtocolAnomalyNames.load(
      organization_id,
      mission_id,
      Enum.map(page, & &1.spacecraft_id),
      Enum.map(page, & &1.source_endpoint_id)
    )
  end

  defp group(row, names) do
    %{
      kind: row.kind,
      cause: row.cause,
      anomalies: row.anomalies,
      spacecraft_count: row.spacecraft_count,
      spacecraft: Enum.map(row.spacecraft_ids || [], &ProtocolAnomalyNames.spacecraft(names, &1)),
      source_endpoints:
        Enum.map(row.endpoint_ids || [], &ProtocolAnomalyNames.endpoint(names, &1)),
      first_seen: row.first_seen,
      last_seen: row.last_seen
    }
  end

  defp anomaly(row, names) do
    %{
      id: row.id,
      kind: row.kind,
      cause: cause(row.metadata),
      recorded_at: row.recorded_at,
      evidence_id: row.evidence_id,
      spacecraft: row.spacecraft_id && ProtocolAnomalyNames.spacecraft(names, row.spacecraft_id),
      source_endpoint:
        row.source_endpoint_id && ProtocolAnomalyNames.endpoint(names, row.source_endpoint_id),
      scid: row.scid,
      vcid: row.vcid,
      map_id: row.map_id,
      frame_seq: row.frame_seq,
      detail: detail(row.kind, row.metadata)
    }
  end

  defp cause(%{"cause" => cause}) when is_binary(cause), do: cause
  defp cause(%{"reason" => reason}) when is_binary(reason), do: reason
  defp cause(_metadata), do: nil

  defp detail(kind, %{} = metadata),
    do: metadata |> Map.take(Map.get(@detail_keys, kind, [])) |> Map.new()

  defp detail(_kind, _metadata), do: %{}

  defp window(organization_id, mission_id, filters) do
    {from, to} = bounds(filters)

    from(a in "protocol_anomalies",
      prefix: "mission_runtime",
      where:
        a.organization_id == ^organization_id and a.mission_id == ^mission_id and
          a.recorded_at >= type(^from, :utc_datetime_usec) and
          a.recorded_at <= type(^to, :utc_datetime_usec)
    )
  end

  defp apply_filters(query, filters) do
    query
    |> filter(:kinds, filters[:kinds], fn q, kinds -> where(q, [a], a.anomaly_kind in ^kinds) end)
    |> filter(:spacecraft_id, filters[:spacecraft_id], &where(&1, [a], a.spacecraft_id == ^&2))
    |> filter(
      :source_endpoint_id,
      filters[:source_endpoint_id],
      &where(&1, [a], a.source_endpoint_ref == ^&2)
    )
  end

  defp filter(query, _name, nil, _fun), do: query
  defp filter(query, _name, [], _fun), do: query
  defp filter(query, _name, value, fun), do: fun.(query, value)

  defp after_key(query, nil), do: query

  defp after_key(query, {recorded_at, id}) do
    where(
      query,
      [a],
      a.recorded_at < type(^recorded_at, :utc_datetime_usec) or
        (a.recorded_at == type(^recorded_at, :utc_datetime_usec) and a.anomaly_id < ^id)
    )
  end

  defp page_size(nil), do: @default_limit
  defp page_size(limit) when is_integer(limit), do: limit |> max(1) |> min(@max_limit)

  defp encode_cursor(%{recorded_at: recorded_at, id: id}),
    do: Base.url_encode64("#{DateTime.to_iso8601(recorded_at)}|#{id}", padding: false)

  defp decode_cursor(nil), do: {:ok, nil}

  defp decode_cursor(cursor) when is_binary(cursor) do
    with {:ok, decoded} <- Base.url_decode64(cursor, padding: false),
         [at, id] when id != "" <- String.split(decoded, "|", parts: 2),
         {:ok, recorded_at, 0} <- DateTime.from_iso8601(at) do
      {:ok, {recorded_at, id}}
    else
      _bad -> {:error, :invalid_cursor}
    end
  end
end
