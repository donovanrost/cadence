defmodule Cadence.Fleet.SpacecraftTypes.SpacecraftTypeStore do
  @moduledoc """
  Persistence boundary for mission-owned spacecraft types.

  Spacecraft types are versioned: each `persist_spacecraft_type/2` call inserts
  a new row keyed by `(mission_id, spacecraft_type_id, version)`. The latest
  active version is what `fetch_spacecraft_type/2` and `list_spacecraft_types/2`
  return; older versions remain queryable via the explicit version-keyed
  fetchers.
  """

  import Ecto.Query

  alias Ecto.Changeset

  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType
  alias Cadence.Fleet.SpacecraftTypes.SpacecraftTypeStore.SpacecraftTypeRow
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Repo

  @max_batch_size 100

  @spec persist_spacecraft_type(binary(), SpacecraftType.t()) ::
          {:ok, SpacecraftType.t()} | {:error, term()}
  def persist_spacecraft_type(organization_id, %SpacecraftType{} = type)
      when is_binary(organization_id) do
    with {:ok, scoped_type} <- put_organization_scope(type, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(scoped_type.organization_id, scoped_type.mission_id),
         {:ok, _row} <-
           Repo.insert(SpacecraftTypeRow.changeset(scoped_type),
             on_conflict: :nothing,
             conflict_target: [:mission_id, :spacecraft_type_id, :version]
           ) do
      fetch_spacecraft_type_version(
        scoped_type.organization_id,
        scoped_type.mission_id,
        scoped_type.spacecraft_type_id,
        scoped_type.version
      )
    else
      {:error, %Changeset{} = changeset} -> {:error, changeset}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  `persist_spacecraft_type/2` for many types of one mission in one insert (`ON CONFLICT DO NOTHING`
  on the same key), then one read of what is stored: `{:ok, %{{type_id, version} => type}}`. The
  first invalid type refuses all (admission of a fleet review, #1020).
  """
  @spec persist_spacecraft_types(binary(), [SpacecraftType.t()]) ::
          {:ok, %{{binary(), pos_integer()} => SpacecraftType.t()}} | {:error, term()}
  def persist_spacecraft_types(_organization_id, []), do: {:ok, %{}}

  def persist_spacecraft_types(
        organization_id,
        [%SpacecraftType{mission_id: mission_id} | _] = types
      )
      when is_binary(organization_id) do
    now = DateTime.utc_now()

    with {:ok, _mission} <- Missions.fetch_mission(organization_id, mission_id),
         {:ok, rows} <- insertable(types, organization_id, now) do
      Repo.insert_all(SpacecraftTypeRow, rows,
        on_conflict: :nothing,
        conflict_target: [:mission_id, :spacecraft_type_id, :version]
      )

      {:ok, stored(organization_id, mission_id, types)}
    end
  end

  defp insertable(types, organization_id, now) do
    types
    |> Enum.reduce_while({:ok, []}, fn type, {:ok, acc} ->
      with {:ok, scoped} <- put_organization_scope(type, organization_id),
           %Changeset{valid?: true} = changeset <- SpacecraftTypeRow.changeset(scoped) do
        row =
          changeset
          |> Changeset.apply_changes()
          |> Map.from_struct()
          |> Map.drop([:__meta__, :id, :updated_at])
          |> Map.put(:inserted_at, now)

        {:cont, {:ok, [row | acc]}}
      else
        %Changeset{} = changeset -> {:halt, {:error, changeset}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, rows} -> {:ok, Enum.reverse(rows)}
      error -> error
    end
  end

  defp stored(organization_id, mission_id, types) do
    ids = Enum.map(types, & &1.spacecraft_type_id)
    keys = MapSet.new(types, &{&1.spacecraft_type_id, &1.version})

    from(row in SpacecraftTypeRow,
      where:
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.spacecraft_type_id in ^ids
    )
    |> Repo.all()
    |> Enum.filter(&MapSet.member?(keys, {&1.spacecraft_type_id, &1.version}))
    |> Map.new(&{{&1.spacecraft_type_id, &1.version}, SpacecraftTypeRow.to_domain(&1)})
  end

  @spec fetch_spacecraft_type(binary(), binary(), binary()) ::
          {:ok, SpacecraftType.t()} | {:error, term()}
  def fetch_spacecraft_type(organization_id, mission_id, spacecraft_type_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(spacecraft_type_id) do
    case latest_versioned_row(organization_id, mission_id, spacecraft_type_id) do
      nil ->
        {:error, :spacecraft_type_not_found}

      %SpacecraftTypeRow{lifecycle_state: "deleted"} ->
        {:error, :spacecraft_type_not_found}

      %SpacecraftTypeRow{} = row ->
        {:ok, SpacecraftTypeRow.to_domain(row)}
    end
  end

  @version_memo :cadence_spacecraft_type_version_memo

  @doc """
  Runs `fun` with profile versions memoized in this process (a configuration pipeline run). A
  profile version is immutable once written, so each one is read once however many spacecraft
  ask for it: a 499-spacecraft profile move read the same version six times per spacecraft
  (director 11-14, step 4's preview). Only found versions are kept; the memo ends with `fun`.
  """
  @spec with_version_memo((-> result)) :: result when result: term()
  def with_version_memo(fun) when is_function(fun, 0) do
    case Process.get(@version_memo) do
      nil ->
        Process.put(@version_memo, %{})

        try do
          fun.()
        after
          Process.delete(@version_memo)
        end

      _already_memoizing ->
        fun.()
    end
  end

  @spec fetch_spacecraft_type_version(binary(), binary(), binary(), pos_integer()) ::
          {:ok, SpacecraftType.t()} | {:error, term()}
  def fetch_spacecraft_type_version(organization_id, mission_id, spacecraft_type_id, version)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(spacecraft_type_id) and is_integer(version) and version > 0 do
    key = {organization_id, mission_id, spacecraft_type_id, version}

    case Process.get(@version_memo) do
      %{^key => profile} ->
        {:ok, profile}

      memo when is_map(memo) ->
        with {:ok, profile} = found <-
               read_version(organization_id, mission_id, spacecraft_type_id, version) do
          Process.put(@version_memo, Map.put(memo, key, profile))
          found
        end

      nil ->
        read_version(organization_id, mission_id, spacecraft_type_id, version)
    end
  end

  defp read_version(organization_id, mission_id, spacecraft_type_id, version) do
    case Repo.get_by(SpacecraftTypeRow,
           organization_id: organization_id,
           mission_id: mission_id,
           spacecraft_type_id: spacecraft_type_id,
           version: version
         ) do
      nil -> {:error, :spacecraft_type_not_found}
      %SpacecraftTypeRow{} = row -> {:ok, SpacecraftTypeRow.to_domain(row)}
    end
  end

  @doc """
  The profile versions (as a query of `%{spacecraft_type_id, version}`) with a routing rule whose
  station entries name one of `station_ids` or one of `transport_ids`. Disabled rules count: an
  override or a later edit can turn them on, and a caller re-plans a superset, never fewer.
  """
  @spec versions_routing_over_query(binary(), binary(), [binary()], [binary()]) :: Ecto.Query.t()
  def versions_routing_over_query(organization_id, mission_id, station_ids, transport_ids) do
    from(type in SpacecraftTypeRow,
      where:
        type.organization_id == ^organization_id and type.mission_id == ^mission_id and
          fragment(
            """
            EXISTS (
              SELECT 1 FROM unnest(?) AS rule, jsonb_array_elements(rule->'stations') AS entry
              WHERE entry->>'ground_station_id' = ANY(?) OR entry->>'transport_id' = ANY(?)
            )
            """,
            type.routing_rules,
            type(^station_ids, {:array, :string}),
            type(^transport_ids, {:array, :string})
          ),
      select: %{spacecraft_type_id: type.spacecraft_type_id, version: type.version}
    )
  end

  @doc "Fetches explicit spacecraft type versions for one bounded batch in one query."
  @spec fetch_spacecraft_type_versions(binary(), binary(), [{binary(), pos_integer()}]) ::
          {:ok, %{optional({binary(), pos_integer()}) => SpacecraftType.t()}}
          | {:error, :batch_bounds_exceeded}
  def fetch_spacecraft_type_versions(organization_id, mission_id, references)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(references) do
    case bounded_references(references) do
      {:error, reason} ->
        {:error, reason}

      {:ok, []} ->
        {:ok, %{}}

      {:ok, references} ->
        predicate =
          Enum.reduce(references, dynamic(false), fn {type_id, version}, acc ->
            dynamic(
              [row],
              ^acc or
                (row.spacecraft_type_id == ^type_id and row.version == ^version)
            )
          end)

        rows =
          SpacecraftTypeRow
          |> where(
            [row],
            row.organization_id == ^organization_id and row.mission_id == ^mission_id
          )
          |> where(^predicate)
          |> Repo.all()

        {:ok,
         Map.new(rows, fn row ->
           {{row.spacecraft_type_id, row.version}, SpacecraftTypeRow.to_domain(row)}
         end)}
    end
  end

  @doc "Fetches the pinned profile versions in bounded batches."
  def fetch_spacecraft_type_versions_in_batches(organization_id, mission_id, references) do
    references
    |> Enum.uniq()
    |> Enum.chunk_every(@max_batch_size)
    |> Enum.reduce_while({:ok, %{}}, fn batch, {:ok, found} ->
      case fetch_spacecraft_type_versions(organization_id, mission_id, batch) do
        {:ok, versions} -> {:cont, {:ok, Map.merge(found, versions)}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp bounded_references(references) do
    references = Enum.take(references, @max_batch_size + 1)

    cond do
      length(references) > @max_batch_size ->
        {:error, :batch_bounds_exceeded}

      not Enum.all?(references, &valid_reference?/1) ->
        {:error, :batch_bounds_exceeded}

      true ->
        {:ok, Enum.uniq(references)}
    end
  end

  # One row per profile, its newest version (`DISTINCT ON`), not every version of every profile.
  defp latest_versions(query) do
    query
    |> order_by([row], asc: row.spacecraft_type_id, desc: row.version)
    |> distinct([row], row.spacecraft_type_id)
  end

  @doc """
  When the newest version of each profile was made, `{profile id, version} => time`, in one statement
  over the newest versions only (the profiles list shows "last change" per profile).
  """
  @spec latest_version_times(binary(), binary()) :: %{
          {binary(), pos_integer()} => DateTime.t()
        }
  def latest_version_times(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    SpacecraftTypeRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> latest_versions()
    |> select([row], {row.spacecraft_type_id, row.version, row.inserted_at})
    |> Repo.all()
    |> Map.new(fn {id, version, at} -> {{id, version}, at} end)
  end

  @spec list_spacecraft_types(binary(), binary()) :: [SpacecraftType.t()]
  def list_spacecraft_types(organization_id, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    SpacecraftTypeRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id
    )
    |> latest_versions()
    |> Repo.all()
    |> Enum.reject(&(&1.lifecycle_state == "deleted"))
    |> Enum.sort_by(& &1.display_name)
    |> Enum.map(&SpacecraftTypeRow.to_domain/1)
  end

  @doc "Version history of one profile, newest first: `[%{version, created_at}]`."
  @spec list_spacecraft_type_version_history(binary(), binary(), binary()) :: [
          %{version: pos_integer(), created_at: DateTime.t()}
        ]
  def list_spacecraft_type_version_history(organization_id, mission_id, spacecraft_type_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(spacecraft_type_id) do
    SpacecraftTypeRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_type_id == ^spacecraft_type_id
    )
    |> order_by([row], desc: row.version)
    |> select([row], %{version: row.version, created_at: row.inserted_at})
    |> Repo.all()
  end

  defp latest_versioned_row(organization_id, mission_id, spacecraft_type_id) do
    SpacecraftTypeRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.spacecraft_type_id == ^spacecraft_type_id
    )
    |> order_by([row], desc: row.version)
    |> limit(1)
    |> Repo.one()
  end

  defp valid_reference?({type_id, version}),
    do: is_binary(type_id) and type_id != "" and is_integer(version) and version > 0

  defp valid_reference?(_reference), do: false

  defp put_organization_scope(%SpacecraftType{} = type, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case type.organization_id do
      nil ->
        {:ok, %SpacecraftType{type | organization_id: organization_id}}

      ^organization_id ->
        {:ok, type}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          type.mission_id}}
    end
  end

  @doc "The distinct catalog revisions the mission's profiles pin (D3, #544). One query."
  @spec pinned_catalog_revision_ids(String.t(), String.t()) :: [String.t()]
  def pinned_catalog_revision_ids(organization_id, mission_id) do
    from(profile in SpacecraftTypeRow,
      where:
        profile.organization_id == ^organization_id and profile.mission_id == ^mission_id and
          not is_nil(profile.catalog_revision_id),
      distinct: true,
      select: profile.catalog_revision_id
    )
    |> Repo.all()
  end
end
