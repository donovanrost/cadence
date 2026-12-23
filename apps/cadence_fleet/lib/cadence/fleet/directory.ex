defmodule Cadence.Fleet.Directory do
  @moduledoc """
  The fleet directory (ADR-026 section 4): the spacecraft and source endpoint identity every area
  needs, read-only and batched.

  Fleet publishes it as the refs of `Contracts` and as the Postgres views
  `fleet.fleet_spacecraft_directory` and `fleet.fleet_source_endpoint_directory`, which
  are the only reads another area's code may make across the fleet's tables (a screen query joins
  them in its one statement). A caller that needs identity (name, SCID, archived or not, which
  spacecraft an endpoint belongs to) asks here, in one call for many ids; one that needs the
  spacecraft's configuration or the endpoint's relay and metadata asks `Spacecraft` or
  `SourceEndpoints`.

  Every function is scoped to an organization and mission. `fetch_*` with a mission only is for
  callers that hold a realized contact with no organization on it.
  """

  import Ecto.Query

  alias Cadence.Fleet.Directory.Contracts.SourceEndpointRef
  alias Cadence.Fleet.Directory.Contracts.SpacecraftRef
  alias Cadence.Fleet.Directory.SourceEndpointView
  alias Cadence.Fleet.Directory.SpacecraftView
  alias Cadence.Fleet.SpacecraftCursor
  alias Cadence.Platform.Repo

  @batch 1_000

  @doc """
  A mission's spacecraft by id; archived ones only with `include_archived: true`.
  """
  @spec spacecraft(binary(), binary(), keyword()) :: [SpacecraftRef.t()]
  def spacecraft(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) do
    SpacecraftView
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> then(fn query ->
      if Keyword.get(opts, :include_archived, false),
        do: query,
        else: where(query, [row], row.lifecycle_state == "active")
    end)
    |> order_by([row], asc: row.spacecraft_id)
    |> Repo.all()
    |> Enum.map(&SpacecraftView.to_ref/1)
  end

  @doc "One spacecraft of a mission, archived or not."
  @spec fetch_spacecraft(binary(), binary(), binary()) ::
          {:ok, SpacecraftRef.t()} | {:error, :spacecraft_not_found}
  def fetch_spacecraft(organization_id, mission_id, spacecraft_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(spacecraft_id) do
    SpacecraftView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_id == ^spacecraft_id
    )
    |> one_spacecraft()
  end

  @doc "`fetch_spacecraft/3` for a caller that knows the mission but not the organization."
  @spec fetch_spacecraft(binary(), binary()) ::
          {:ok, SpacecraftRef.t()} | {:error, :spacecraft_not_found}
  def fetch_spacecraft(mission_id, spacecraft_id)
      when is_binary(mission_id) and is_binary(spacecraft_id) do
    SpacecraftView
    |> where([row], row.mission_id == ^mission_id and row.spacecraft_id == ^spacecraft_id)
    |> one_spacecraft()
  end

  defp one_spacecraft(query) do
    case Repo.one(query) do
      nil -> {:error, :spacecraft_not_found}
      %SpacecraftView{} = row -> {:ok, SpacecraftView.to_ref(row)}
    end
  end

  @doc """
  Any number of named spacecraft of a mission, keyed by id, read in batches of #{@batch}. Ids that
  aren't the mission's are absent. `{:error, :batch_bounds_exceeded}` if an id is not a non-empty
  string.
  """
  @spec spacecraft_by_ids(binary(), binary(), [binary()]) ::
          {:ok, %{optional(binary()) => SpacecraftRef.t()}} | {:error, :batch_bounds_exceeded}
  def spacecraft_by_ids(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    if Enum.all?(spacecraft_ids, &(is_binary(&1) and &1 != "")) do
      refs =
        spacecraft_ids
        |> Enum.uniq()
        |> Enum.chunk_every(@batch)
        |> Enum.flat_map(fn ids ->
          SpacecraftView
          |> where(
            [row],
            row.organization_id == ^organization_id and row.mission_id == ^mission_id and
              row.spacecraft_id in ^ids
          )
          |> Repo.all()
        end)
        |> Map.new(&{&1.spacecraft_id, SpacecraftView.to_ref(&1)})

      {:ok, refs}
    else
      {:error, :batch_bounds_exceeded}
    end
  end

  @doc "The mission's spacecraft that hold any of `scids`, keyed by SCID (archived ones keep theirs)."
  @spec spacecraft_by_scids(binary(), binary(), [non_neg_integer()]) ::
          %{optional(non_neg_integer()) => SpacecraftRef.t()}
  def spacecraft_by_scids(_organization_id, _mission_id, []), do: %{}

  def spacecraft_by_scids(organization_id, mission_id, scids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(scids) do
    scids
    |> Enum.uniq()
    |> Enum.chunk_every(@batch)
    |> Enum.flat_map(fn chunk ->
      SpacecraftView
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.scid in ^chunk
      )
      |> Repo.all()
    end)
    |> Map.new(&{&1.scid, SpacecraftView.to_ref(&1)})
  end

  @search_default 20
  @search_max 50

  @doc """
  The mission's active spacecraft whose name contains `q` (any case) or whose SCID starts with it, a
  page at a time (QA-2316): what a scope picker asks as the person types, so no screen needs the
  whole fleet. Options: `:q` (blank matches all), `:limit` (1 to #{@search_max}, default
  #{@search_default}), `:cursor` (the previous page's `next_cursor`).

  Sorted by name then id (bytewise), so a page boundary neither repeats nor skips a spacecraft that
  stays; `matched` counts every match, not the page.
  """
  @spec search_spacecraft(binary(), binary(), keyword()) ::
          {:ok,
           %{
             spacecraft: [SpacecraftRef.t()],
             matched: non_neg_integer(),
             next_cursor: binary() | nil
           }}
          | {:error, :invalid_cursor}
  def search_spacecraft(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    limit = search_limit(Keyword.get(opts, :limit))

    with {:ok, after_key} <- SpacecraftCursor.decode(Keyword.get(opts, :cursor)) do
      matching =
        SpacecraftView
        |> where(
          [row],
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.lifecycle_state == "active"
        )
        |> matching_text(Keyword.get(opts, :q))

      rows =
        matching
        |> after_name(after_key)
        |> order_by([row],
          asc: fragment(~s(? COLLATE "C"), row.display_name),
          asc: row.spacecraft_id
        )
        |> limit(^(limit + 1))
        |> Repo.all()

      {page, more} = Enum.split(rows, limit)

      {:ok,
       %{
         spacecraft: Enum.map(page, &SpacecraftView.to_ref/1),
         matched: Repo.aggregate(matching, :count),
         next_cursor:
           if(more != [],
             do:
               page
               |> List.last()
               |> then(&SpacecraftCursor.encode({&1.display_name, &1.spacecraft_id}))
           )
       }}
    end
  end

  defp search_limit(limit) when is_integer(limit) and limit in 1..@search_max, do: limit
  defp search_limit(_limit), do: @search_default

  defp matching_text(query, q) when is_binary(q) do
    case String.trim(q) do
      "" ->
        query

      text ->
        pattern = "%" <> escape_like(text) <> "%"
        prefix = escape_like(text) <> "%"

        where(
          query,
          [row],
          ilike(row.display_name, ^pattern) or fragment("?::text LIKE ?", row.scid, ^prefix)
        )
    end
  end

  defp matching_text(query, _none), do: query

  defp escape_like(text), do: String.replace(text, ["\\", "%", "_"], &("\\" <> &1))

  defp after_name(query, nil), do: query

  defp after_name(query, {name, id}),
    do:
      where(
        query,
        [row],
        fragment(~s(? COLLATE "C" > ? COLLATE "C"), row.display_name, ^name) or
          (row.display_name == ^name and row.spacecraft_id > ^id)
      )

  @doc """
  The ids of a mission's active spacecraft whose integer `metadata.plane` is `plane`, in one
  statement (the `plane` column of the view, the one plane rule). A plane nobody flies is `[]`.
  """
  @spec ids_in_plane(binary(), binary(), integer()) :: [binary()]
  def ids_in_plane(organization_id, mission_id, plane)
      when is_binary(organization_id) and is_binary(mission_id) and is_integer(plane) do
    SpacecraftView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state == "active" and row.plane == ^plane
    )
    |> order_by([row], asc: row.spacecraft_id)
    |> select([row], row.spacecraft_id)
    |> Repo.all()
  end

  @doc """
  The given spacecraft (`ranked`: `{spacecraft_id, at}`) grouped by plane, in one statement: per
  plane (`nil`: none, last) its `count`, its earliest `at` (`since`) and the ids of the first
  `limit` by `at`, then id. The plane is read in SQL, so the rows read are the pages, not the
  spacecraft.
  """
  @spec grouped_by_plane(binary(), binary(), [{binary(), DateTime.t()}], pos_integer()) :: [
          %{plane: integer() | nil, count: pos_integer(), since: DateTime.t(), ids: [binary()]}
        ]
  def grouped_by_plane(_organization_id, _mission_id, [], _limit), do: []

  def grouped_by_plane(organization_id, mission_id, ranked, limit)
      when is_binary(organization_id) and is_binary(mission_id) and is_integer(limit) and
             limit > 0 do
    ids = Enum.map(ranked, &elem(&1, 0))
    times = Enum.map(ranked, &elem(&1, 1))

    members =
      from(
        given in fragment(
          "SELECT * FROM unnest(?::text[], ?::timestamptz[]) AS t(spacecraft_id, at)",
          type(^ids, {:array, :string}),
          type(^times, {:array, :utc_datetime_usec})
        ),
        left_join: row in SpacecraftView,
        on:
          row.spacecraft_id == given.spacecraft_id and row.organization_id == ^organization_id and
            row.mission_id == ^mission_id,
        select: %{
          id: given.spacecraft_id,
          plane: row.plane,
          at: given.at
        }
      )

    from(member in subquery(members),
      windows: [by_plane: [partition_by: member.plane]],
      select: %{
        plane: member.plane,
        id: member.id,
        at: member.at,
        count: over(count(member.id), :by_plane),
        since: over(min(member.at), :by_plane),
        rank: over(row_number(), partition_by: member.plane, order_by: [member.at, member.id])
      }
    )
    |> subquery()
    |> where([ranked], ranked.rank <= ^limit)
    |> order_by([ranked], asc_nulls_last: ranked.plane, asc: ranked.rank)
    |> Repo.all()
    |> Enum.chunk_by(& &1.plane)
    |> Enum.map(fn [first | _rest] = page ->
      %{plane: first.plane, count: first.count, since: first.since, ids: Enum.map(page, & &1.id)}
    end)
  end

  @doc "A mission's source endpoints, by id."
  @spec source_endpoints(binary(), binary()) :: [SourceEndpointRef.t()]
  def source_endpoints(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    SourceEndpointView
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> order_by([row], asc: row.id)
    |> Repo.all()
    |> Enum.map(&SourceEndpointView.to_ref/1)
  end

  @doc "One source endpoint of a mission."
  @spec fetch_source_endpoint(binary(), binary(), binary()) ::
          {:ok, SourceEndpointRef.t()} | {:error, :source_endpoint_not_found}
  def fetch_source_endpoint(organization_id, mission_id, id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(id) do
    SourceEndpointView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and row.id == ^id
    )
    |> one_endpoint()
  end

  @doc "`fetch_source_endpoint/3` for a caller that knows the mission but not the organization."
  @spec fetch_source_endpoint(binary(), binary()) ::
          {:ok, SourceEndpointRef.t()} | {:error, :source_endpoint_not_found}
  def fetch_source_endpoint(mission_id, id) when is_binary(mission_id) and is_binary(id) do
    SourceEndpointView
    |> where([row], row.mission_id == ^mission_id and row.id == ^id)
    |> one_endpoint()
  end

  defp one_endpoint(query) do
    case Repo.one(query) do
      nil -> {:error, :source_endpoint_not_found}
      %SourceEndpointView{} = row -> {:ok, SourceEndpointView.to_ref(row)}
    end
  end

  @doc "The ids among `ids` that exist as the mission's source endpoints (one query)."
  @spec existing_source_endpoint_ids(binary(), [binary()]) :: [binary()]
  def existing_source_endpoint_ids(mission_id, ids) when is_binary(mission_id) and is_list(ids) do
    SourceEndpointView
    |> where([row], row.mission_id == ^mission_id and row.id in ^ids)
    |> select([row], row.id)
    |> Repo.all()
  end

  @doc "The named source endpoints of a mission, keyed by id; unknown ids are absent."
  @spec source_endpoints_by_ids(binary(), binary(), [binary()]) ::
          %{optional(binary()) => SourceEndpointRef.t()}
  def source_endpoints_by_ids(_organization_id, _mission_id, []), do: %{}

  def source_endpoints_by_ids(organization_id, mission_id, ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(ids) do
    ids
    |> Enum.filter(&is_binary/1)
    |> Enum.uniq()
    |> Enum.chunk_every(500)
    |> Enum.flat_map(fn chunk ->
      SourceEndpointView
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.id in ^chunk
      )
      |> Repo.all()
    end)
    |> Map.new(&{&1.id, SourceEndpointView.to_ref(&1)})
  end

  @doc """
  The source endpoints of the named spacecraft, grouped by spacecraft id in endpoint-id order; a
  spacecraft with none is absent.
  """
  @spec source_endpoints_by_spacecraft(binary(), binary(), [binary()]) ::
          %{optional(binary()) => [SourceEndpointRef.t()]}
  def source_endpoints_by_spacecraft(_organization_id, _mission_id, []), do: %{}

  def source_endpoints_by_spacecraft(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    SourceEndpointView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_id in ^spacecraft_ids
    )
    |> order_by([row], asc: row.id)
    |> Repo.all()
    |> Enum.map(&SourceEndpointView.to_ref/1)
    |> Enum.group_by(& &1.spacecraft_id)
  end

  @doc """
  The display name of the active spacecraft each endpoint of `mission_ids` belongs to, keyed by
  `{mission_id, source_endpoint_id}`; an endpoint of an archived spacecraft is absent. One
  statement whatever the number of missions.
  """
  @spec active_spacecraft_names_by_endpoint(binary(), [binary()]) ::
          %{{binary(), binary()} => binary()}
  def active_spacecraft_names_by_endpoint(_organization_id, []), do: %{}

  def active_spacecraft_names_by_endpoint(organization_id, mission_ids)
      when is_binary(organization_id) and is_list(mission_ids) do
    from(endpoint in SourceEndpointView,
      join: craft in SpacecraftView,
      on:
        craft.organization_id == endpoint.organization_id and
          craft.mission_id == endpoint.mission_id and
          craft.spacecraft_id == endpoint.spacecraft_id,
      where:
        endpoint.organization_id == ^organization_id and endpoint.mission_id in ^mission_ids and
          craft.lifecycle_state == "active",
      select: {{endpoint.mission_id, endpoint.id}, craft.display_name}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  The spacecraft each endpoint belongs to, in one read: `%{source_endpoint_id => spacecraft_id}`.
  An unknown endpoint, or one with no spacecraft, is absent.
  """
  @spec spacecraft_ids_of_source_endpoints(binary(), binary(), [binary()]) ::
          %{optional(binary()) => binary()}
  def spacecraft_ids_of_source_endpoints(organization_id, mission_id, ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(ids) do
    organization_id
    |> source_endpoints_by_ids(mission_id, ids)
    |> Enum.flat_map(fn
      {id, %SourceEndpointRef{spacecraft_id: spacecraft_id}} when is_binary(spacecraft_id) ->
        [{id, spacecraft_id}]

      _no_spacecraft ->
        []
    end)
    |> Map.new()
  end

  @doc "The mission's source endpoints that carry any of `scids`, grouped by SCID."
  @spec source_endpoints_by_scids(binary(), binary(), [non_neg_integer()]) ::
          %{optional(non_neg_integer()) => [SourceEndpointRef.t()]}
  def source_endpoints_by_scids(_organization_id, _mission_id, []), do: %{}

  def source_endpoints_by_scids(organization_id, mission_id, scids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(scids) do
    SourceEndpointView
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.scid in ^Enum.uniq(scids)
    )
    |> order_by([row], asc: row.id)
    |> Repo.all()
    |> Enum.map(&SourceEndpointView.to_ref/1)
    |> Enum.group_by(& &1.scid)
  end
end
