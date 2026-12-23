defmodule Cadence.Fleet.Spacecraft.SpacecraftStore.FleetPage do
  @moduledoc """
  The console fleet's reads in one statement each (R73, QA-5001): a worst-first page of a mission's
  active spacecraft with the counts of the fleet and of the filter, the ids a filter keeps, and the
  compact layout row of every spacecraft. Nothing here loads the roster: the page's rows are the
  only full rows read.

  The state of a spacecraft is a fact the caller holds (limits and receipts the runtime keeps), not
  a column. The caller judges it once and passes `facts` for the spacecraft it has heard from: per
  id its `rank` (0 worst .. 4 best; an id with no fact is rank 3, never heard), its `violating`
  count, whether it is `fresh` and when it was last received. This module orders and counts by
  those numbers and does not know what makes a spacecraft stale.

  Order: rank, more violating points, SCID (none last), id. The `after` key of the next page is the
  last row's `{rank, violating, scid, id}` (`scid` nil for none).
  """

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.SpacecraftRow
  alias Cadence.Platform.Repo

  # A SCID is under 1024; this sorts after every one (a spacecraft with none is last).
  @no_scid 2_147_483_648

  @type facts :: %{
          ids: [binary()],
          rank: [0..4],
          violating: [non_neg_integer()],
          fresh: [boolean()],
          received_at: [DateTime.t() | nil],
          in_contact: [binary()]
        }

  @type filter :: [
          rank_in: [0..4],
          plane: integer(),
          profile: binary(),
          q: binary(),
          contact: boolean(),
          ids: [binary()]
        ]

  @type counts :: %{
          total: non_neg_integer(),
          critical: non_neg_integer(),
          caution: non_neg_integer(),
          stale: non_neg_integer(),
          never_heard: non_neg_integer(),
          nominal: non_neg_integer(),
          fresh: non_neg_integer(),
          in_contact: non_neg_integer()
        }

  # The ranked, filtered active rows. The name is lowered by ICU's Unicode rules, as
  # `String.downcase/1` lowers the text asked for: `lower/1` alone follows the database's ctype,
  # which folds only ASCII in a `C` database. `plane` is the directory view's column, the one
  # plane rule (R106).
  @base """
  WITH facts AS (
    SELECT * FROM unnest($3::text[], $4::int[], $5::int[], $6::bool[], $7::timestamptz[])
      AS f(id, rank, violating, fresh, received_at)
  ),
  base AS (
    SELECT s.spacecraft_id AS id, s.display_name, s.scid, s.spacecraft_type_id,
           dir.plane,
           coalesce(f.rank, 3) AS rank,
           coalesce(f.violating, 0) AS violating,
           coalesce(f.fresh, false) AS fresh,
           f.received_at,
           s.spacecraft_id = ANY($8::text[]) AS in_contact
    FROM fleet.mission_spacecraft s
    JOIN fleet.fleet_spacecraft_directory dir ON dir.spacecraft_id = s.spacecraft_id
      AND dir.organization_id = $1 AND dir.mission_id = $2
    LEFT JOIN facts f ON f.id = s.spacecraft_id
    WHERE s.organization_id = $1 AND s.mission_id = $2 AND s.lifecycle_state = 'active'
  ),
  kept AS (
    SELECT *, (
      ($9::int[] IS NULL OR rank = ANY($9::int[]))
      AND ($10::bigint IS NULL OR plane = $10::bigint)
      AND ($11::text IS NULL OR spacecraft_type_id = $11::text)
      AND ($12::text IS NULL
           OR strpos(lower(display_name COLLATE "und-x-icu"), $12::text) > 0
           OR left(scid::text, length($13::text)) = $13::text)
      AND ($14::bool IS NOT TRUE OR in_contact)
      AND ($15::text[] IS NULL OR id = ANY($15::text[]))
    ) AS keep
    FROM base
  )
  """

  @order "rank, violating DESC, coalesce(scid, #{@no_scid}), id COLLATE \"C\""

  @aggregates fn prefix, extra ->
    where = fn condition -> "count(*) FILTER (WHERE #{extra}#{condition})" end

    [
      {"total", "true"},
      {"critical", "rank = 0"},
      {"caution", "rank = 1"},
      {"stale", "rank = 2"},
      {"never_heard", "rank = 3"},
      {"nominal", "rank = 4"},
      {"fresh", "fresh"},
      {"in_contact", "in_contact"}
    ]
    |> Enum.map_join(",\n", fn {name, condition} ->
      "#{where.(condition)} AS #{prefix}#{name}"
    end)
  end

  @totals """
  SELECT #{@aggregates.("a_", "")},
         #{@aggregates.("m_", "keep AND ")},
         (SELECT array_agg(DISTINCT plane ORDER BY plane) FROM base WHERE plane IS NOT NULL) AS planes,
         max(received_at) AS last_received_at
  FROM kept
  """

  @page_sql @base <>
              """
              , totals AS (#{@totals})
              SELECT t.*, p.id AS p_id, p.rank AS p_rank, p.violating AS p_violating,
                     s.organization_id, s.mission_id, s.display_name, s.scid, s.spacecraft_type_id,
                     s.spacecraft_type_version, s.metadata, s.lifecycle_state,
                     s.commanding_enabled, s.telemetry_enabled
              FROM totals t
              LEFT JOIN LATERAL (
                SELECT k.id, k.rank, k.violating, k.scid FROM kept k
                WHERE k.keep
                  AND ($16::int IS NULL
                       OR (k.rank, -k.violating, coalesce(k.scid, #{@no_scid})::bigint, k.id COLLATE "C")
                          > ($16::int, -$17::int, $18::bigint, $19::text COLLATE "C"))
                ORDER BY #{@order}
                LIMIT $20::int
              ) p ON true
              LEFT JOIN fleet.mission_spacecraft s ON s.spacecraft_id = p.id
              ORDER BY p.rank, p.violating DESC, coalesce(p.scid, #{@no_scid}), p.id COLLATE "C"
              """

  @ids_sql @base <>
             """
             SELECT id FROM kept WHERE keep ORDER BY #{@order} LIMIT $16::int
             """

  @layout_sql """
  SELECT s.spacecraft_id, s.display_name, s.scid, s.spacecraft_type_id,
         jsonb_build_object(
           'plane', d.doc->'plane',
           'slot', d.doc->'slot',
           'orbit', jsonb_build_object('mean_anomaly_deg', d.doc#>'{orbit,mean_anomaly_deg}')
         ) AS metadata
  FROM fleet.mission_spacecraft s,
       LATERAL (SELECT coalesce(s.metadata->'value', s.metadata) AS doc) d
  WHERE s.organization_id = $1 AND s.mission_id = $2 AND s.lifecycle_state = 'active'
  """

  @doc """
  One page: `%{rows, next_after, all, matched, planes, last_received_at}`. `rows` are
  `%{spacecraft: %Spacecraft{}, rank: _, violating: _}` (at most `:limit`), `all` the counts of the
  mission's active spacecraft and `matched` those the filter keeps (both `counts`), `planes` the
  planes the active fleet flies. `next_after` is the key of the last row when more follow.
  """
  @spec page(binary(), binary(), facts(), filter(), keyword()) :: %{
          rows: [map()],
          next_after: {integer(), integer(), integer() | nil, binary()} | nil,
          all: counts(),
          matched: counts(),
          planes: [integer()],
          last_received_at: DateTime.t() | nil
        }
  def page(organization_id, mission_id, facts, filter, opts) do
    limit = Keyword.fetch!(opts, :limit)
    {after_rank, after_violating, after_scid, after_id} = after_params(Keyword.get(opts, :after))

    result =
      Repo.query!(
        @page_sql,
        [organization_id, mission_id | fact_params(facts)] ++
          filter_params(filter) ++
          [after_rank, after_violating, after_scid, after_id, limit + 1]
      )

    [totals | _rest] = maps = to_maps(result)
    rows = for %{"p_id" => id} = row when is_binary(id) <- maps, do: page_row(row)
    {page, more} = Enum.split(rows, limit)

    %{
      rows: page,
      next_after: if(more != [], do: page |> List.last() |> key()),
      all: counts(totals, "a_"),
      matched: counts(totals, "m_"),
      planes: totals["planes"] || [],
      last_received_at: totals["last_received_at"]
    }
  end

  @doc "The ids the filter keeps, worst first, at most `limit`: `{ids, truncated?}`."
  @spec ids(binary(), binary(), facts(), filter(), pos_integer()) :: {[binary()], boolean()}
  def ids(organization_id, mission_id, facts, filter, limit) do
    %{rows: rows} =
      Repo.query!(
        @ids_sql,
        [organization_id, mission_id | fact_params(facts)] ++ filter_params(filter) ++ [limit + 1]
      )

    {kept, rest} = rows |> Enum.map(&hd/1) |> Enum.split(limit)
    {kept, rest != []}
  end

  @doc """
  What the layout draws of every active spacecraft, one statement: id, name, SCID, profile id and
  the three metadata values the matrix places (`plane`, `slot`, `orbit.mean_anomaly_deg`) as a
  small document, so the whole `metadata` of each is not read. Spacecraft structs with only those
  fields set.
  """
  @spec layout_rows(binary(), binary()) :: [Spacecraft.t()]
  def layout_rows(organization_id, mission_id) do
    @layout_sql
    |> Repo.query!([organization_id, mission_id])
    |> to_maps()
    |> Enum.map(fn row ->
      Spacecraft.new(%{
        spacecraft_id: row["spacecraft_id"],
        organization_id: organization_id,
        mission_id: mission_id,
        display_name: row["display_name"],
        scid: row["scid"],
        spacecraft_type_id: row["spacecraft_type_id"],
        metadata: row["metadata"]
      })
    end)
  end

  defp fact_params(facts) do
    [facts.ids, facts.rank, facts.violating, facts.fresh, facts.received_at, facts.in_contact]
  end

  # $9..$15: rank list, plane, profile, lowered text, trimmed text, contact flag, ids.
  defp filter_params(filter) do
    text = filter |> Keyword.get(:q) |> blank_to_nil()

    [
      Keyword.get(filter, :rank_in),
      Keyword.get(filter, :plane),
      Keyword.get(filter, :profile),
      text && String.downcase(text),
      text,
      Keyword.get(filter, :contact),
      Keyword.get(filter, :ids)
    ]
  end

  defp blank_to_nil(nil), do: nil

  defp blank_to_nil(text) do
    case String.trim(text) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp after_params(nil), do: {nil, nil, nil, nil}

  defp after_params({rank, violating, scid, id}),
    do: {rank, violating, scid || @no_scid, id}

  defp key(%{spacecraft: spacecraft, rank: rank, violating: violating}),
    do: {rank, violating, spacecraft.scid, spacecraft.spacecraft_id}

  defp page_row(row) do
    schema =
      Repo.load(SpacecraftRow, %{
        spacecraft_id: row["p_id"],
        organization_id: row["organization_id"],
        mission_id: row["mission_id"],
        display_name: row["display_name"],
        scid: row["scid"],
        spacecraft_type_id: row["spacecraft_type_id"],
        spacecraft_type_version: row["spacecraft_type_version"],
        metadata: row["metadata"],
        lifecycle_state: row["lifecycle_state"],
        commanding_enabled: row["commanding_enabled"],
        telemetry_enabled: row["telemetry_enabled"]
      })

    %{
      spacecraft: SpacecraftRow.to_domain(schema),
      rank: row["p_rank"],
      violating: row["p_violating"]
    }
  end

  defp counts(row, prefix) do
    Map.new(
      ~w(total critical caution stale never_heard nominal fresh in_contact),
      &{String.to_existing_atom(&1), Map.fetch!(row, prefix <> &1)}
    )
  end

  defp to_maps(%{columns: columns, rows: rows}),
    do: Enum.map(rows, fn row -> columns |> Enum.zip(row) |> Map.new() end)
end
