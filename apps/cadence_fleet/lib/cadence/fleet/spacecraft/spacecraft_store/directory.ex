defmodule Cadence.Fleet.Spacecraft.SpacecraftStore.Directory do
  @moduledoc """
  The Setup directory's queries (#796): a page of a mission's active spacecraft by name then id,
  and the mission-wide counts its subtitle reads, each in one query. Nothing here loads the fleet.
  """

  import Ecto.Query

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.SpacecraftRow
  alias Cadence.Platform.Repo

  @doc """
  The active spacecraft after `after_key` (`{name, id}` or nil), at most `limit`, by name then id.
  `filter` is `%{text: binary() | nil, profile_ids: [binary()]}`: a craft matches when its name
  contains the text (case-insensitive), its SCID starts with it, or its profile is one of
  `profile_ids`.
  """
  @spec page(binary(), binary(), {binary(), binary()} | nil, pos_integer(), map()) ::
          [Spacecraft.t()]
  def page(organization_id, mission_id, after_key, limit, filter) do
    organization_id
    |> active(mission_id)
    |> matching(filter)
    |> after_name(after_key)
    |> order_by([row],
      asc: fragment(~s(? COLLATE "C"), row.display_name),
      asc: row.spacecraft_id
    )
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&SpacecraftRow.to_domain/1)
  end

  # The integer a metadata key holds (an integer, or text of one): the rule of
  # `SpacecraftMetadata.integer/2`, so the neighbours agree with the rows' plane and slot. The
  # column holds the document as `JsonDocument.wrap_value/1` wrote it, `{"value": {...}}`.
  @neighbours_sql """
  WITH me AS (
    SELECT CASE WHEN doc->>'plane' ~ '^-?[0-9]{1,9}$' THEN (doc->>'plane')::int END AS plane
    FROM fleet.mission_spacecraft s,
         LATERAL (SELECT CASE WHEN s.metadata ? 'value' THEN s.metadata->'value' ELSE s.metadata END AS doc) d
    WHERE s.organization_id = $1 AND s.mission_id = $2 AND s.spacecraft_id = $3
      AND s.lifecycle_state = 'active'
  ),
  peers AS (
    SELECT s.spacecraft_id, s.scid, s.display_name,
           CASE WHEN doc->>'slot' ~ '^-?[0-9]{1,9}$' THEN (doc->>'slot')::int END AS slot,
           CASE WHEN doc->>'plane' ~ '^-?[0-9]{1,9}$' THEN (doc->>'plane')::int END AS plane,
           me.plane AS my_plane
    FROM fleet.mission_spacecraft s,
         LATERAL (SELECT CASE WHEN s.metadata ? 'value' THEN s.metadata->'value' ELSE s.metadata END AS doc) d,
         me
    WHERE s.organization_id = $1 AND s.mission_id = $2 AND s.lifecycle_state = 'active'
  ),
  ordered AS (
    SELECT spacecraft_id,
           lag(spacecraft_id) OVER w AS prev_id, lag(scid) OVER w AS prev_scid,
           lag(display_name) OVER w AS prev_name,
           lead(spacecraft_id) OVER w AS next_id, lead(scid) OVER w AS next_scid,
           lead(display_name) OVER w AS next_name
    FROM peers
    WHERE my_plane IS NULL OR plane = my_plane
    WINDOW w AS (
      ORDER BY CASE WHEN my_plane IS NULL THEN scid ELSE COALESCE(slot, scid) END NULLS LAST,
               scid NULLS LAST, spacecraft_id
    )
  )
  SELECT prev_id, prev_scid, prev_name, next_id, next_scid, next_name
  FROM ordered WHERE spacecraft_id = $3
  """

  @doc """
  The spacecraft before and after `spacecraft_id` for the detail screen's previous and next:
  its plane in slot order (then SCID), or the whole active fleet by SCID when it has no plane.
  `{:ok, %{prev: ref | nil, next: ref | nil}}` with refs `%{id, scid, name}`, one statement, however
  large the fleet; `{:error, :spacecraft_not_found}` for an id that is not an active spacecraft
  of the mission.
  """
  @spec neighbours(binary(), binary(), binary()) ::
          {:ok, %{prev: map() | nil, next: map() | nil}} | {:error, :spacecraft_not_found}
  def neighbours(organization_id, mission_id, spacecraft_id) do
    %{rows: rows} =
      Repo.query!(@neighbours_sql, [organization_id, mission_id, spacecraft_id])

    case rows do
      [[prev_id, prev_scid, prev_name, next_id, next_scid, next_name]] ->
        {:ok,
         %{
           prev: neighbour(prev_id, prev_scid, prev_name),
           next: neighbour(next_id, next_scid, next_name)
         }}

      [] ->
        {:error, :spacecraft_not_found}
    end
  end

  defp neighbour(nil, _scid, _name), do: nil
  defp neighbour(id, scid, name), do: %{id: id, scid: scid, name: name}

  @doc """
  The mission's counts: `total`, `profiles` (distinct profiles bound), `without_profile`
  and `without_scid`. Who has been heard is Telemetry's to count. What routing rules cover is Ground network's to count
  (`Comms.count_without_usable_rule/2`).
  """
  @spec counts(binary(), binary()) :: %{atom() => non_neg_integer()}
  def counts(organization_id, mission_id) do
    organization_id
    |> active(mission_id)
    |> select([row], %{
      total: count(row.spacecraft_id),
      profiles: count(row.spacecraft_type_id, :distinct),
      without_profile: filter(count(row.spacecraft_id), is_nil(row.spacecraft_type_id)),
      without_scid: filter(count(row.spacecraft_id), is_nil(row.scid))
    })
    |> Repo.one()
  end

  defp active(organization_id, mission_id) do
    from(row in SpacecraftRow,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.lifecycle_state == "active"
    )
  end

  defp after_name(query, nil), do: query

  defp after_name(query, {name, id}),
    do:
      where(
        query,
        [row],
        fragment(~s(? COLLATE "C" > ? COLLATE "C"), row.display_name, ^name) or
          (row.display_name == ^name and row.spacecraft_id > ^id)
      )

  defp matching(query, %{text: text} = filter) when is_binary(text) and text != "" do
    like = "%" <> escape_like(text) <> "%"
    scid_prefix = escape_like(text) <> "%"
    profile_ids = Map.get(filter, :profile_ids, [])

    where(
      query,
      [row],
      ilike(row.display_name, ^like) or
        fragment("?::text LIKE ?", row.scid, ^scid_prefix) or
        row.spacecraft_type_id in ^profile_ids
    )
  end

  defp matching(query, _filter), do: query

  defp escape_like(text), do: String.replace(text, ["\\", "%", "_"], &("\\" <> &1))
end
