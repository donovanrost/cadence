defmodule Cadence.ContactPlanning.ContactRequirements.TemplateTargets.Reads do
  @moduledoc """
  Which spacecraft template targets apply to, answered in SQL over the fleet directory
  (`fleet.fleet_spacecraft_directory`: id, profile pin and plane of the active craft), so no read
  holds the roster (R76, QA-1902). A caller names its targets as `[{key, target_document}]` (a
  normalized document, `TemplateTargets.normalize/1`) and gets back only what it needs: counts,
  grouped counts, membership of the craft it asks about, or the ids a materialization acts on.
  Every statement here is one round trip. `members_cte/0` is the one place the target rule is
  written for SQL (DEC-R76-2: a plane is the integer plane Fleet reads everywhere).
  """

  alias Cadence.Platform.Repo
  alias Ecto.Adapters.SQL

  @type target :: {binary(), map()}

  # $1 the targets, $2 organization, $3 mission. `included` is membership before exclusions (the
  # preview says which exclusions fall outside it); `members` is what the target applies to.
  @members """
  WITH targets AS (
    SELECT t->>'key' AS key, t->'target'->>'kind' AS kind,
           t->'target'->>'spacecraft_type_id' AS type_id,
           (t->'target'->>'plane')::bigint AS plane
      FROM jsonb_array_elements($1::jsonb) t),
  target_ids AS (
    SELECT t->>'key' AS key, 'in' AS side, i.id
      FROM jsonb_array_elements($1::jsonb) t
      CROSS JOIN LATERAL jsonb_array_elements_text(
        coalesce(t->'target'->'spacecraft_ids', '[]'::jsonb)) AS i(id)
    UNION ALL
    SELECT t->>'key', 'out', i.id
      FROM jsonb_array_elements($1::jsonb) t
      CROSS JOIN LATERAL jsonb_array_elements_text(
        coalesce(t->'target'->'exclude_spacecraft_ids', '[]'::jsonb)) AS i(id)),
  craft AS (
    SELECT spacecraft_id, spacecraft_type_id, plane
      FROM fleet.fleet_spacecraft_directory
     WHERE organization_id = $2 AND mission_id = $3 AND lifecycle_state = 'active'),
  included AS (
    SELECT t.key, c.spacecraft_id
      FROM targets t
      JOIN craft c ON
           (t.kind = 'profile' AND c.spacecraft_type_id = t.type_id)
        OR (t.kind = 'plane' AND c.plane = t.plane)
        OR (t.kind = 'spacecraft_ids' AND EXISTS (
              SELECT 1 FROM target_ids i
               WHERE i.key = t.key AND i.side = 'in' AND i.id = c.spacecraft_id))),
  members AS (
    SELECT n.key, n.spacecraft_id FROM included n
     WHERE NOT EXISTS (
       SELECT 1 FROM target_ids x
        WHERE x.key = n.key AND x.side = 'out' AND x.id = n.spacecraft_id))
  """

  @doc "The shared CTE text (`members`, `included`, `craft`, `targets`, `target_ids`); params 1 to 3."
  @spec members_cte() :: binary()
  def members_cte, do: @members

  @doc "The jsonb parameter for `targets`."
  @spec encode([target()]) :: [map()]
  def encode(targets),
    do: Enum.map(targets, fn {key, target} -> %{"key" => key, "target" => target} end)

  @doc """
  Per key: how many active craft the target applies to, and the excluded ids the target would not
  have included anyway. `%{key => %{count, outside}}`; a key with no craft counts 0.
  """
  @spec counts(binary(), binary(), [target()]) :: %{
          binary() => %{count: non_neg_integer(), outside: [binary()]}
        }
  def counts(_organization_id, _mission_id, []), do: %{}

  def counts(organization_id, mission_id, targets) do
    sql =
      @members <>
        """
        SELECT t.key,
               (SELECT count(*) FROM members m WHERE m.key = t.key),
               coalesce((SELECT array_agg(x.id ORDER BY x.id) FROM target_ids x
                          WHERE x.key = t.key AND x.side = 'out'
                            AND NOT EXISTS (SELECT 1 FROM included n
                                             WHERE n.key = x.key AND n.spacecraft_id = x.id)),
                        '{}')
          FROM targets t
        """

    sql
    |> query([encode(targets), organization_id, mission_id])
    |> Map.new(fn [key, count, outside] -> {key, %{count: count, outside: outside}} end)
  end

  @doc """
  The mission's active craft, how many the targets together cover, and the uncovered ones by
  profile pin (`nil`: none). `%{total, covered, uncovered: [{type_id | nil, count}]}`.
  """
  @spec coverage(binary(), binary(), [target()]) :: %{
          total: non_neg_integer(),
          covered: non_neg_integer(),
          uncovered: [{binary() | nil, pos_integer()}]
        }
  def coverage(organization_id, mission_id, targets) do
    sql =
      @members <>
        """
        SELECT 'total', NULL::text, count(*) FROM craft
        UNION ALL
        SELECT 'covered', NULL::text, count(DISTINCT spacecraft_id) FROM members
        UNION ALL
        SELECT 'uncovered', c.spacecraft_type_id::text, count(*) FROM craft c
         WHERE NOT EXISTS (SELECT 1 FROM members m WHERE m.spacecraft_id = c.spacecraft_id)
         GROUP BY c.spacecraft_type_id
        """

    rows = query(sql, [encode(targets), organization_id, mission_id])

    %{
      total: count_of(rows, "total"),
      covered: count_of(rows, "covered"),
      uncovered: for(["uncovered", type, c] <- rows, do: {type, c})
    }
  end

  defp count_of(rows, name) do
    case Enum.find(rows, &match?([^name | _], &1)) do
      [_name, _type, count] -> count
      nil -> 0
    end
  end

  @doc "`%{key => [id]}` sorted by id (a reviewed start's hash follows the order); keys with none map to `[]`."
  @spec ids(binary(), binary(), [target()]) :: %{binary() => [binary()]}
  def ids(_organization_id, _mission_id, []), do: %{}

  def ids(organization_id, mission_id, targets) do
    sql = @members <> "SELECT key, spacecraft_id FROM members ORDER BY key, spacecraft_id"

    grouped =
      sql
      |> query([encode(targets), organization_id, mission_id])
      |> Enum.group_by(&hd/1, &List.last/1)

    Map.new(targets, fn {key, _target} -> {key, Map.get(grouped, key, [])} end)
  end

  @doc "The `{key, spacecraft_id}` pairs, of those asked about, whose craft the key's target applies to."
  @spec among(binary(), binary(), [target()], [{binary(), binary()}]) :: MapSet.t()
  def among(_organization_id, _mission_id, _targets, []), do: MapSet.new()

  def among(organization_id, mission_id, targets, pairs) do
    {keys, ids} = Enum.unzip(pairs)

    sql =
      @members <>
        """
        SELECT p.key, p.id FROM unnest($4::text[], $5::text[]) AS p(key, id)
         WHERE EXISTS (SELECT 1 FROM members m WHERE m.key = p.key AND m.spacecraft_id = p.id)
        """

    sql
    |> query([encode(targets), organization_id, mission_id, keys, ids])
    |> MapSet.new(fn [key, id] -> {key, id} end)
  end

  @doc "The ids that are not active craft of the mission, in the order given."
  @spec unknown_ids(binary(), binary(), [binary()]) :: [binary()]
  def unknown_ids(_organization_id, _mission_id, []), do: []

  def unknown_ids(organization_id, mission_id, ids) do
    sql = """
    SELECT i.id FROM unnest($3::text[]) WITH ORDINALITY AS i(id, n)
     WHERE NOT EXISTS (
       SELECT 1 FROM fleet.fleet_spacecraft_directory d
        WHERE d.organization_id = $1 AND d.mission_id = $2 AND d.lifecycle_state = 'active'
          AND d.spacecraft_id = i.id)
     ORDER BY i.n
    """

    sql |> query([organization_id, mission_id, ids]) |> Enum.map(&hd/1)
  end

  @doc false
  @spec query(binary(), list()) :: [list()]
  def query(sql, params), do: Repo |> SQL.query!(sql, params) |> Map.fetch!(:rows)
end
