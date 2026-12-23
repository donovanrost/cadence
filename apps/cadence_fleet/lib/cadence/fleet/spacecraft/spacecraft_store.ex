defmodule Cadence.Fleet.Spacecraft.SpacecraftStore do
  @moduledoc """
  Persistence boundary for mission-owned spacecraft.
  """

  alias Cadence.Platform.Listing.Contracts.Page
  alias Cadence.Platform.ScopedReadUpdates

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.ArchiveListeners
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.SpacecraftRow
  alias Cadence.Fleet.SpacecraftTypes.SpacecraftTypeStore
  alias Cadence.Platform.JsonDocument
  alias Cadence.Platform.Listing
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Repo

  def fetch_pinned_profile(_mission, %Spacecraft{spacecraft_type_id: nil}), do: {:ok, nil}

  def fetch_pinned_profile(mission, %Spacecraft{
        spacecraft_type_id: type_id,
        spacecraft_type_version: version
      })
      when is_binary(type_id) and is_integer(version) do
    case SpacecraftTypeStore.fetch_spacecraft_type_version(
           mission.organization_id,
           mission.mission_id,
           type_id,
           version
         ) do
      {:ok, profile} -> {:ok, profile}
      {:error, _reason} -> {:ok, nil}
    end
  end

  def fetch_pinned_profile(_mission, _spacecraft), do: {:ok, nil}

  @max_batch_size 100

  @type list_filter ::
          :missing_profile
          | :missing_scid
          | {:profile, binary()}
          | {:stale_versions, %{optional(binary()) => pos_integer()}}

  @type list_opt ::
          {:search, binary() | nil}
          | {:filter, list_filter() | nil}
          | {:sort, {:display_name | :scid | :spacecraft_id, :asc | :desc}}
          | {:page, pos_integer()}
          | {:page_size, pos_integer()}

  @spec persist_spacecraft(binary(), Spacecraft.t()) :: {:ok, Spacecraft.t()} | {:error, term()}
  def persist_spacecraft(organization_id, %Spacecraft{} = spacecraft)
      when is_binary(organization_id) do
    with {:ok, scoped_spacecraft} <- put_organization_scope(spacecraft, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(scoped_spacecraft.organization_id, scoped_spacecraft.mission_id),
         {:ok, _row} <-
           Repo.insert(SpacecraftRow.changeset(scoped_spacecraft),
             on_conflict: :nothing,
             conflict_target: [:mission_id, :spacecraft_id]
           ) do
      {:ok, scoped_spacecraft}
    else
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
    |> notify_configuration_change()
  end

  @spec persist_spacecraft(Spacecraft.t()) :: {:ok, Spacecraft.t()} | {:error, term()}
  def persist_spacecraft(%Spacecraft{} = spacecraft) do
    case Repo.insert(SpacecraftRow.changeset(spacecraft),
           on_conflict: :nothing,
           conflict_target: [:mission_id, :spacecraft_id]
         ) do
      {:ok, %SpacecraftRow{} = row} ->
        {:ok, SpacecraftRow.to_domain(row)}

      {:error, %Changeset{} = changeset} ->
        {:error, changeset}

      {:error, reason} ->
        {:error, reason}
    end
    |> notify_configuration_change()
  end

  @spec update_spacecraft(binary(), Spacecraft.t()) :: {:ok, Spacecraft.t()} | {:error, term()}
  def update_spacecraft(organization_id, %Spacecraft{} = spacecraft)
      when is_binary(organization_id) do
    with {:ok, scoped_spacecraft} <- put_organization_scope(spacecraft, organization_id),
         {:ok, %SpacecraftRow{} = row} <-
           fetch_spacecraft_row(
             scoped_spacecraft.organization_id,
             scoped_spacecraft.mission_id,
             scoped_spacecraft.spacecraft_id
           ) do
      case row
           |> SpacecraftRow.update_changeset(scoped_spacecraft)
           |> Repo.update() do
        {:ok, %SpacecraftRow{} = updated_row} -> {:ok, SpacecraftRow.to_domain(updated_row)}
        {:error, %Changeset{} = changeset} -> {:error, changeset}
        {:error, reason} -> {:error, reason}
      end
    end
    |> notify_configuration_change()
  end

  @doc """
  Moves spacecraft to `version` of their profile in one statement (a profile rollout across the
  fleet, director 11-14): `{:ok, %{spacecraft_id => spacecraft}}` as stored. Announces the
  configuration change once.
  """
  @spec set_profile_version(binary(), binary(), [binary()], pos_integer()) ::
          {:ok, %{binary() => Spacecraft.t()}}
  def set_profile_version(_organization_id, _mission_id, [], _version), do: {:ok, %{}}

  def set_profile_version(organization_id, mission_id, spacecraft_ids, version)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) and
             is_integer(version) and version > 0 do
    {_count, rows} =
      SpacecraftRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.spacecraft_id in ^spacecraft_ids
      )
      |> select([row], row)
      |> Repo.update_all(set: [spacecraft_type_version: version])

    ScopedReadUpdates.publish(:spacecraft_configuration_changed, organization_id, mission_id)
    {:ok, Map.new(rows, &{&1.spacecraft_id, SpacecraftRow.to_domain(&1)})}
  end

  @doc """
  Sets a spacecraft's commanding and telemetry switches (L22; the change-set kind is their only
  writer). `switches`: `%{commanding_enabled: bool, telemetry_enabled: bool}`.
  """
  @spec put_switches(binary(), binary(), binary(), map()) ::
          {:ok, Spacecraft.t()} | {:error, term()}
  def put_switches(organization_id, mission_id, spacecraft_id, switches) when is_map(switches) do
    with {:ok, %SpacecraftRow{} = row} <-
           fetch_spacecraft_row(organization_id, mission_id, spacecraft_id) do
      case row |> SpacecraftRow.switches_changeset(switches) |> Repo.update() do
        {:ok, %SpacecraftRow{} = updated} -> {:ok, SpacecraftRow.to_domain(updated)}
        {:error, reason} -> {:error, reason}
      end
    end
    |> notify_configuration_change()
  end

  @spec fetch_spacecraft(binary(), binary()) :: {:ok, Spacecraft.t()} | {:error, term()}
  def fetch_spacecraft(mission_id, spacecraft_id)
      when is_binary(mission_id) and is_binary(spacecraft_id) do
    case Repo.get_by(SpacecraftRow, mission_id: mission_id, spacecraft_id: spacecraft_id) do
      nil -> {:error, :spacecraft_not_found}
      %SpacecraftRow{} = row -> {:ok, SpacecraftRow.to_domain(row)}
    end
  end

  @doc """
  Locks the given mission spacecraft in one statement, in id order (`FOR UPDATE`, so a single-row
  locker taking the same rows in the same order can't deadlock with it), and returns them by id.
  `{:error, :spacecraft_not_found}` if any is missing. Call it inside a transaction: the locks last
  until it ends (admission, #1020).
  """
  @spec lock_spacecraft(binary(), binary(), [binary()]) ::
          {:ok, %{binary() => Spacecraft.t()}} | {:error, :spacecraft_not_found}
  def lock_spacecraft(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    ids = Enum.uniq(spacecraft_ids)

    rows =
      from(row in SpacecraftRow,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.spacecraft_id in ^ids,
        order_by: [asc: row.spacecraft_id],
        lock: "FOR UPDATE"
      )
      |> Repo.all()

    if length(rows) == length(ids),
      do: {:ok, Map.new(rows, &{&1.spacecraft_id, SpacecraftRow.to_domain(&1)})},
      else: {:error, :spacecraft_not_found}
  end

  @doc """
  Sets many spacecraft's profile pin and metadata in one statement: `updates` is `[%{spacecraft_id,
  spacecraft_type_id, spacecraft_type_version, metadata}]`. What admitting a review does to each
  spacecraft, once for the whole review (#1020). Announces the configuration change once.
  """
  @spec put_pins(binary(), binary(), [map()]) :: :ok
  def put_pins(_organization_id, _mission_id, []), do: :ok

  def put_pins(organization_id, mission_id, updates)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(updates) do
    ids = Enum.map(updates, & &1.spacecraft_id)
    types = Enum.map(updates, & &1.spacecraft_type_id)
    versions = Enum.map(updates, & &1.spacecraft_type_version)

    metadata =
      Enum.map(updates, &(&1.metadata |> JsonDocument.wrap_value() |> Jason.encode!()))

    from(row in SpacecraftRow,
      join:
        pin in fragment(
          "SELECT * FROM unnest(?::text[], ?::text[], ?::int[], ?::text[]) AS t(spacecraft_id, type_id, type_version, metadata)",
          type(^ids, {:array, :string}),
          type(^types, {:array, :string}),
          type(^versions, {:array, :integer}),
          type(^metadata, {:array, :string})
        ),
      on: pin.spacecraft_id == row.spacecraft_id,
      where: row.organization_id == ^organization_id and row.mission_id == ^mission_id,
      update: [
        set: [
          spacecraft_type_id: pin.type_id,
          spacecraft_type_version: pin.type_version,
          metadata: fragment("?::jsonb", pin.metadata)
        ]
      ]
    )
    |> Repo.update_all([])

    ScopedReadUpdates.publish(:spacecraft_configuration_changed, organization_id, mission_id)
    :ok
  end

  @spec fetch_spacecraft(binary(), binary(), binary()) ::
          {:ok, Spacecraft.t()} | {:error, term()}
  def fetch_spacecraft(organization_id, mission_id, spacecraft_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(spacecraft_id) do
    case fetch_spacecraft_row(organization_id, mission_id, spacecraft_id) do
      {:ok, %SpacecraftRow{} = row} -> {:ok, SpacecraftRow.to_domain(row)}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Loads any number of explicitly named spacecraft in bounded fleet batches."
  @spec fetch_spacecrafts_in_batches(binary(), binary(), [binary()]) ::
          {:ok, %{optional(binary()) => Spacecraft.t()}} | {:error, :batch_bounds_exceeded}
  def fetch_spacecrafts_in_batches(organization_id, mission_id, spacecraft_ids)
      when is_list(spacecraft_ids) do
    if Enum.all?(spacecraft_ids, &(is_binary(&1) and &1 != "")) do
      spacecraft =
        spacecraft_ids
        |> Enum.uniq()
        |> Enum.chunk_every(1_000)
        |> Enum.flat_map(&scoped_spacecraft_rows(organization_id, mission_id, &1))
        |> Map.new(fn row -> {row.spacecraft_id, SpacecraftRow.to_domain(row)} end)

      {:ok, spacecraft}
    else
      {:error, :batch_bounds_exceeded}
    end
  end

  @doc "The most spacecraft ids `fetch_spacecrafts/3` takes in one call."
  @spec max_batch_size() :: pos_integer()
  def max_batch_size, do: @max_batch_size

  @doc "Fetches at most one bounded batch of mission spacecraft in one query."
  @spec fetch_spacecrafts(binary(), binary(), [binary()]) ::
          {:ok, %{optional(binary()) => Spacecraft.t()}} | {:error, :batch_bounds_exceeded}
  def fetch_spacecrafts(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    case bounded_spacecraft_ids(spacecraft_ids) do
      {:error, reason} ->
        {:error, reason}

      {:ok, []} ->
        {:ok, %{}}

      {:ok, ids} ->
        rows = scoped_spacecraft_rows(organization_id, mission_id, ids)
        {:ok, Map.new(rows, fn row -> {row.spacecraft_id, SpacecraftRow.to_domain(row)} end)}
    end
  end

  defp scoped_spacecraft_rows(organization_id, mission_id, ids) do
    from(row in SpacecraftRow,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.spacecraft_id in ^ids
    )
    |> Repo.all()
  end

  @doc """
  Curated display names for a bounded set of mission spacecraft; no metadata is loaded. Rows are
  `%{"id", "name"}`, plus `"scid"` with `scid: true` (the names read, #847).
  """
  def display_names(organization_id, mission_id, spacecraft_ids, opts \\ []) do
    with {:ok, ids} <- bounded_spacecraft_ids(spacecraft_ids) do
      query =
        from(row in SpacecraftRow,
          where:
            row.organization_id == ^organization_id and row.mission_id == ^mission_id and
              row.spacecraft_id in ^ids,
          select: %{"id" => row.spacecraft_id, "name" => row.display_name}
        )

      query =
        if Keyword.get(opts, :scid, false),
          do: select_merge(query, [row], %{"scid" => row.scid}),
          else: query

      {:ok, Repo.all(query)}
    end
  end

  @doc """
  The first `limit` of `spacecraft_ids` by name then id, as `%{"id", "name"}`: a bounded answer
  however many ids are asked about (one query, the ids as an array), for a screen that names a few
  of many (#796). Spacecraft that aren't the mission's are left out.
  """
  @spec name_sample(binary(), binary(), [binary()], pos_integer()) :: [map()]
  def name_sample(_organization_id, _mission_id, [], _limit), do: []

  def name_sample(organization_id, mission_id, spacecraft_ids, limit)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) and
             is_integer(limit) and limit > 0 do
    from(row in SpacecraftRow,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.spacecraft_id in ^spacecraft_ids,
      order_by: [asc: row.display_name, asc: row.spacecraft_id],
      limit: ^limit,
      select: %{"id" => row.spacecraft_id, "name" => row.display_name}
    )
    |> Repo.all()
  end

  @doc """
  `name_sample/4` for several id sets at once, in one statement: `%{key => [%{"id", "name"}]}`,
  each key's first `limit` craft by name then id. Keys with no craft of the mission are absent.
  """
  @spec name_samples(binary(), binary(), %{term() => [binary()]}, pos_integer()) :: %{
          term() => [map()]
        }
  def name_samples(organization_id, mission_id, ids_by_key, limit)
      when is_binary(organization_id) and is_binary(mission_id) and is_map(ids_by_key) and
             is_integer(limit) and limit > 0 do
    keyed = for {key, ids} <- ids_by_key, id <- Enum.uniq(ids), do: {key, id}

    if keyed == [] do
      %{}
    else
      indexes = ids_by_key |> Map.keys() |> Enum.with_index() |> Map.new()
      by_index = Map.new(indexes, fn {key, index} -> {index, key} end)
      positions = Enum.map(keyed, fn {key, _id} -> Map.fetch!(indexes, key) end)
      ids = Enum.map(keyed, &elem(&1, 1))

      ranked =
        from(row in SpacecraftRow,
          join:
            pair in fragment(
              "SELECT * FROM unnest(?::integer[], ?::text[]) AS t(position, id)",
              ^positions,
              ^ids
            ),
          on: pair.id == row.spacecraft_id,
          where: row.organization_id == ^organization_id and row.mission_id == ^mission_id,
          select: %{
            position: pair.position,
            id: row.spacecraft_id,
            name: row.display_name,
            rank:
              over(row_number(),
                partition_by: pair.position,
                order_by: [asc: row.display_name, asc: row.spacecraft_id]
              )
          }
        )

      from(r in subquery(ranked),
        where: r.rank <= ^limit,
        order_by: [asc: r.position, asc: r.rank],
        select: {r.position, %{"id" => r.id, "name" => r.name}}
      )
      |> Repo.all()
      |> Enum.group_by(&Map.fetch!(by_index, elem(&1, 0)), &elem(&1, 1))
    end
  end

  @doc """
  One page of `spacecraft_ids` (the mission's only), as `%{"id", "name", "scid"}` sorted by name
  then id after `after_key` (`{name, id}` or nil), and how many of the ids are the mission's: a
  keyset page over an id set however large (#678).
  """
  @spec names_page_of(binary(), binary(), [binary()], {binary(), binary()} | nil, pos_integer()) ::
          {[map()], non_neg_integer()}
  def names_page_of(_organization_id, _mission_id, [], _after_key, _limit), do: {[], 0}

  def names_page_of(organization_id, mission_id, spacecraft_ids, after_key, limit)
      when is_integer(limit) and limit > 0 do
    scoped =
      from(row in SpacecraftRow,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.spacecraft_id in ^spacecraft_ids
      )

    rows =
      scoped
      |> order_by([row], asc: row.display_name, asc: row.spacecraft_id)
      |> limit(^limit)
      |> select([row], %{
        "id" => row.spacecraft_id,
        "name" => row.display_name,
        "scid" => row.scid
      })
      |> after_name(after_key)
      |> Repo.all()

    {rows, Repo.aggregate(scoped, :count)}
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

  defp bounded_spacecraft_ids(spacecraft_ids) do
    ids = Enum.take(spacecraft_ids, @max_batch_size + 1)

    cond do
      length(ids) > @max_batch_size ->
        {:error, :batch_bounds_exceeded}

      not Enum.all?(ids, &(is_binary(&1) and &1 != "")) ->
        {:error, :batch_bounds_exceeded}

      true ->
        {:ok, Enum.uniq(ids)}
    end
  end

  @spec list_spacecraft(binary()) :: [Spacecraft.t()]
  def list_spacecraft(mission_id) when is_binary(mission_id) do
    SpacecraftRow
    |> where([row], row.mission_id == ^mission_id)
    |> active()
    |> order_by([row], asc: row.spacecraft_id)
    |> Repo.all()
    |> Enum.map(&SpacecraftRow.to_domain/1)
  end

  @doc "A mission's spacecraft; archived ones only with `include_archived: true` (#49/#50)."
  @spec list_spacecraft(binary(), binary(), keyword()) :: [Spacecraft.t()]
  def list_spacecraft(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) do
    SpacecraftRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> then(&if(Keyword.get(opts, :include_archived, false), do: &1, else: active(&1)))
    |> order_by([row], asc: row.spacecraft_id)
    |> Repo.all()
    |> Enum.map(&SpacecraftRow.to_domain/1)
  end

  @doc "The active mission spacecraft identities needed by contact coverage reads."
  def active_identities(organization_id, mission_id) do
    SpacecraftRow
    |> where([r], r.organization_id == ^organization_id and r.mission_id == ^mission_id)
    |> active()
    |> select([r], %{id: r.spacecraft_id, name: r.display_name, scid: r.scid})
    |> Repo.all()
  end

  @doc """
  The mission's spacecraft (archived ones included) whose name, lowered and trimmed, is one of
  `keys`: one statement whatever the number of keys. QA-5004: names are not unique, so the dry run
  of an Add warns about these instead of refusing them.
  """
  @spec named(binary(), binary(), [String.t()]) :: [
          %{id: binary(), name: String.t(), scid: non_neg_integer() | nil, archived?: boolean()}
        ]
  def named(_organization_id, _mission_id, []), do: []

  def named(organization_id, mission_id, keys)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(keys) do
    SpacecraftRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        fragment("lower(btrim(?)) = ANY(?)", row.display_name, type(^keys, {:array, :string}))
    )
    |> order_by([row], asc: row.scid, asc: row.spacecraft_id)
    |> select([row], %{
      id: row.spacecraft_id,
      name: row.display_name,
      scid: row.scid,
      archived?: row.lifecycle_state != "active"
    })
    |> Repo.all()
  end

  @doc """
  The SCIDs the mission's spacecraft hold, archived ones included (they keep theirs), sorted: one
  row holding the set (at most 1,023 SCIDs, so the set is bounded whatever the fleet).
  """
  @spec scids(binary(), binary()) :: [non_neg_integer()]
  def scids(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    SpacecraftRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        not is_nil(row.scid)
    )
    |> select(
      [row],
      fragment("COALESCE(array_agg(DISTINCT ? ORDER BY ?), '{}')", row.scid, row.scid)
    )
    |> Repo.one()
  end

  @doc """
  Spacecraft pinned to a profile, ordered by name. Options: `version:` (only that version),
  `spacecraft_ids:` (only those spacecraft).
  """
  @spec list_pinned_to_profile(binary(), binary(), binary(), keyword()) :: [Spacecraft.t()]
  def list_pinned_to_profile(organization_id, mission_id, spacecraft_type_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(spacecraft_type_id) and is_list(opts) do
    SpacecraftRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_type_id == ^spacecraft_type_id
    )
    |> active()
    |> pinned_filter(opts)
    |> order_by([row], asc: row.display_name, asc: row.spacecraft_id)
    |> Repo.all()
    |> Enum.map(&SpacecraftRow.to_domain/1)
  end

  @doc """
  The ids of the active spacecraft whose pinned profile version has a routing rule over one of the
  ground stations or transports: the only spacecraft a change to those can re-route (one
  statement; the profiles that name them are found first, then the craft pinned to those versions).
  """
  @spec ids_routing_over(binary(), binary(), [binary()], [binary()]) :: [binary()]
  def ids_routing_over(_organization_id, _mission_id, [], []), do: []

  def ids_routing_over(organization_id, mission_id, station_ids, transport_ids)
      when is_binary(organization_id) and is_binary(mission_id) do
    versions =
      SpacecraftTypeStore.versions_routing_over_query(
        organization_id,
        mission_id,
        station_ids,
        transport_ids
      )

    SpacecraftRow
    |> join(:inner, [row], type in subquery(versions),
      on:
        type.spacecraft_type_id == row.spacecraft_type_id and
          type.version == row.spacecraft_type_version
    )
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> active()
    |> select([row], row.spacecraft_id)
    |> Repo.all()
  end

  @doc """
  Archives a spacecraft (#49/#50): it leaves the mission's lists, fleet and planning targets but
  keeps its id, SCID and history. Reads by id still find it. Its future predicted passes go
  (#891): the archive tells its listeners (`Cadence.Fleet.Spacecraft.ArchiveListeners`), and ground
  network stages a pass-prediction run for it.
  """
  @spec archive_spacecraft(binary(), binary(), binary(), map()) ::
          {:ok, Spacecraft.t()} | {:error, :spacecraft_not_found}
  def archive_spacecraft(organization_id, mission_id, spacecraft_id, actor) do
    SpacecraftRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_id == ^spacecraft_id
    )
    |> lock("FOR UPDATE")
    |> Repo.one()
    |> case do
      nil ->
        {:error, :spacecraft_not_found}

      row ->
        row
        |> SpacecraftRow.archive_changeset(actor)
        |> Repo.update()
        |> case do
          {:ok, archived} ->
            :ok = ArchiveListeners.archived(organization_id, mission_id, [spacecraft_id])

            {:ok, SpacecraftRow.to_domain(archived)}

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  defp active(query), do: where(query, [row], row.lifecycle_state == "active")

  defp pinned_filter(query, opts) do
    Enum.reduce(opts, query, fn
      {:version, version}, query -> where(query, [row], row.spacecraft_type_version == ^version)
      {:spacecraft_ids, ids}, query -> where(query, [row], row.spacecraft_id in ^ids)
    end)
  end

  @doc "Counts a mission's active spacecraft in SQL, without loading their records."
  @spec count_mission_spacecraft(binary(), binary()) :: non_neg_integer()
  def count_mission_spacecraft(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    SpacecraftRow
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> active()
    |> Repo.aggregate(:count, :spacecraft_id)
  end

  @doc """
  Which of `spacecraft_ids` are not the mission's active spacecraft (archived, or not the
  mission's at all), in SQL: one statement over the ids, answering with the exceptions only, so
  its rows follow the archive and not the fleet.
  """
  @spec inactive_ids_among(binary(), binary(), [binary()]) :: [binary()]
  def inactive_ids_among(_organization_id, _mission_id, []), do: []

  def inactive_ids_among(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    active =
      from(row in SpacecraftRow,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.lifecycle_state == "active" and row.spacecraft_id == parent_as(:given).id
      )

    from(given in fragment("SELECT unnest(?::text[]) AS id", ^spacecraft_ids),
      as: :given,
      where: not exists(active),
      select: given.id
    )
    |> Repo.all()
  end

  @doc """
  The mission's active spacecraft other than `spacecraft_ids` (the ones never heard, to a caller
  that passes the heard ones): how many there are, and the ids of the first `limit` by SCID (a
  craft with no SCID after those with one), then id. One statement.
  """
  @spec active_excluding_page(binary(), binary(), [binary()], pos_integer()) ::
          %{count: non_neg_integer(), ids: [binary()]}
  def active_excluding_page(organization_id, mission_id, spacecraft_ids, limit)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) and
             is_integer(limit) and limit > 0 do
    rows =
      organization_id
      |> active_fleet_query(mission_id)
      |> where([row], row.spacecraft_id not in ^spacecraft_ids)
      |> order_by([row], asc_nulls_last: row.scid, asc: row.spacecraft_id)
      |> limit(^limit)
      |> select([row], {row.spacecraft_id, over(count(row.spacecraft_id))})
      |> Repo.all()

    %{count: rows |> List.first({nil, 0}) |> elem(1), ids: Enum.map(rows, &elem(&1, 0))}
  end

  @doc """
  Returns one page of a mission's spacecraft, filtered and sorted.

  Search is `ILIKE` over `display_name` and `scid` cast to text — intentionally
  unindexed: the base query is already narrowed by the indexed
  `(organization_id, mission_id)` scope, and per-mission fleets are expected to
  stay in the hundreds. Revisit (trigram index) only if a mission exceeds ~10k
  spacecraft.
  """
  @spec list_spacecraft_page(binary(), binary(), [list_opt()]) :: Page.t()
  def list_spacecraft_page(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) do
    %{page: page, page_size: page_size, offset: offset} = Listing.page_opts(opts)

    filtered =
      SpacecraftRow
      |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
      |> active()
      |> apply_search(opts[:search])
      |> apply_filter(opts[:filter])

    items =
      filtered
      |> apply_sort(Keyword.get(opts, :sort, {:spacecraft_id, :asc}))
      |> limit(^page_size)
      |> offset(^offset)
      |> Repo.all()
      |> Enum.map(&SpacecraftRow.to_domain/1)

    %Page{
      items: items,
      total_count: Repo.aggregate(filtered, :count),
      page: page,
      page_size: page_size
    }
  end

  @doc """
  Fleet-wide aggregates for a mission's spacecraft, computed in two queries:
  overall/missing counts and per-(profile, version) counts. Drift is derived
  by the caller from `profile_version_counts` against latest active profile
  versions.
  """
  @spec fleet_summary(binary(), binary()) :: %{
          total: non_neg_integer(),
          missing_scid: non_neg_integer(),
          missing_profile: non_neg_integer(),
          profile_version_counts: [
            %{
              spacecraft_type_id: binary(),
              spacecraft_type_version: pos_integer() | nil,
              count: non_neg_integer()
            }
          ]
        }
  def fleet_summary(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    base = active_fleet_query(organization_id, mission_id)

    totals =
      base
      |> select([row], %{
        total: count(row.spacecraft_id),
        missing_scid: filter(count(row.spacecraft_id), is_nil(row.scid)),
        missing_profile: filter(count(row.spacecraft_id), is_nil(row.spacecraft_type_id))
      })
      |> Repo.one()

    profile_version_counts =
      base
      |> where([row], not is_nil(row.spacecraft_type_id))
      |> group_by([row], [row.spacecraft_type_id, row.spacecraft_type_version])
      |> select([row], %{
        spacecraft_type_id: row.spacecraft_type_id,
        spacecraft_type_version: row.spacecraft_type_version,
        count: count(row.spacecraft_id)
      })
      |> Repo.all()

    Map.put(totals, :profile_version_counts, profile_version_counts)
  end

  @doc "The scoped active fleet for mission-wide aggregate queries."
  @spec active_fleet_query(binary(), binary()) :: Ecto.Query.t()
  def active_fleet_query(organization_id, mission_id) do
    SpacecraftRow
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> active()
  end

  defp apply_search(query, search) when is_binary(search) and search != "" do
    pattern = "%" <> Listing.escape_like(search) <> "%"

    where(
      query,
      [row],
      ilike(row.display_name, ^pattern) or
        ilike(fragment("CAST(? AS TEXT)", row.scid), ^pattern)
    )
  end

  defp apply_search(query, _search), do: query

  defp apply_filter(query, :missing_profile),
    do: where(query, [row], is_nil(row.spacecraft_type_id))

  defp apply_filter(query, :missing_scid), do: where(query, [row], is_nil(row.scid))

  defp apply_filter(query, {:profile, spacecraft_type_id}),
    do: where(query, [row], row.spacecraft_type_id == ^spacecraft_type_id)

  defp apply_filter(query, {:stale_versions, latest_versions})
       when is_map(latest_versions) do
    condition =
      Enum.reduce(latest_versions, dynamic(false), fn {type_id, latest}, dyn ->
        dynamic(
          [row],
          ^dyn or
            (row.spacecraft_type_id == ^type_id and row.spacecraft_type_version < ^latest)
        )
      end)

    where(query, ^condition)
  end

  defp apply_filter(query, nil), do: query

  defp apply_sort(query, {:display_name, dir}) when dir in [:asc, :desc],
    do: order_by(query, [row], [{^dir, row.display_name}, asc: row.spacecraft_id])

  defp apply_sort(query, {:scid, :asc}),
    do: order_by(query, [row], asc_nulls_last: row.scid, asc: row.spacecraft_id)

  defp apply_sort(query, {:scid, :desc}),
    do: order_by(query, [row], desc_nulls_last: row.scid, asc: row.spacecraft_id)

  defp apply_sort(query, {:spacecraft_id, dir}) when dir in [:asc, :desc],
    do: order_by(query, [row], [{^dir, row.spacecraft_id}])

  defp fetch_spacecraft_row(organization_id, mission_id, spacecraft_id) do
    case Repo.get_by(
           SpacecraftRow,
           organization_id: organization_id,
           mission_id: mission_id,
           spacecraft_id: spacecraft_id
         ) do
      nil -> {:error, :spacecraft_not_found}
      %SpacecraftRow{} = row -> {:ok, row}
    end
  end

  defp put_organization_scope(%Spacecraft{} = spacecraft, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case spacecraft.organization_id do
      nil ->
        {:ok, %Spacecraft{spacecraft | organization_id: organization_id}}

      ^organization_id ->
        {:ok, spacecraft}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          spacecraft.mission_id}}
    end
  end

  defp notify_configuration_change({:ok, resource} = result),
    do:
      ScopedReadUpdates.publish_result(
        result,
        :spacecraft_configuration_changed,
        resource.organization_id,
        resource.mission_id
      )

  defp notify_configuration_change(result), do: result
end
