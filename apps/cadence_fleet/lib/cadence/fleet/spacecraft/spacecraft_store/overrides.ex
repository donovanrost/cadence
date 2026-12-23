defmodule Cadence.Fleet.Spacecraft.SpacecraftStore.Overrides do
  @moduledoc """
  Per-spacecraft overrides of profile values (`docs/apogee/domain/profile-routing.md` §2.3).

  Paths are profile schema paths marked overridable (`Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema`), plus the
  routing paths `routing.<rule_id>.excluded_stations` (list of station ids) and
  `routing.<rule_id>.enabled` (boolean). Values are stored wrapped as `%{"value" => term}`.
  "Since rN" comes from the change-set ledger, not from this table.
  """

  import Ecto.Query

  alias Cadence.Fleet.Spacecraft.SpacecraftStore.OverrideRow
  alias Cadence.Fleet.Spacecraft.SpacecraftStore.SpacecraftRow
  alias Cadence.Fleet.SpacecraftTypes.Contracts.SpacecraftType.Schema
  alias Cadence.Platform.Repo

  # Rows a bulk write carries at 9 columns each stay far under Postgres' 65,535 parameters.
  @insert_chunk 1_000

  @routing ~r/\Arouting\.[A-Za-z0-9][A-Za-z0-9_.:-]*\.(excluded_stations|enabled)\z/

  @type override :: %{
          value: term(),
          reason: String.t() | nil,
          set_by: map() | nil,
          set_at: DateTime.t()
        }

  @doc "Whether a path may be overridden."
  @spec overridable?(String.t()) :: boolean()
  # D3 (#544): composition_id is the per-craft pin, a change-set path only. It isn't a schema
  # field, so the console's kind editor shows no raw id field before its reads move (D2c).
  def overridable?(path) when is_binary(path) do
    Regex.match?(@routing, path) or path == "composition_id" or path in schema_paths()
  end

  def overridable?(_path), do: false

  @spec list(String.t(), String.t(), [String.t()]) :: %{String.t() => %{String.t() => override()}}
  def list(organization_id, mission_id, spacecraft_ids) when is_list(spacecraft_ids) do
    OverrideRow
    |> where(
      [o],
      o.organization_id == ^organization_id and o.mission_id == ^mission_id and
        o.spacecraft_id in ^spacecraft_ids
    )
    |> Repo.all()
    |> Enum.group_by(& &1.spacecraft_id)
    |> Map.new(fn {id, rows} -> {id, Map.new(rows, &{&1.path, view(&1)})} end)
  end

  @doc """
  The overrides held by the active spacecraft pinned to a profile (or by one of them, with
  `spacecraft_id`), each with its spacecraft's name, in one statement joined to the fleet: the
  rows are the overrides, never the profile's spacecraft.
  """
  @spec list_for_profile(String.t(), String.t(), String.t(), String.t() | nil) :: [
          %{
            spacecraft_id: String.t(),
            display_name: String.t(),
            path: String.t(),
            override: override()
          }
        ]
  def list_for_profile(organization_id, mission_id, spacecraft_type_id, spacecraft_id \\ nil) do
    organization_id
    |> profile_overrides(mission_id, spacecraft_type_id, spacecraft_id)
    |> Repo.all()
    |> Enum.map(&profile_override/1)
  end

  @doc """
  One page of `list_for_profile/4`, by spacecraft name, spacecraft id, then path: `limit` rows
  after the key `{name, spacecraft_id, path}` of the last row of the page before (nil for the
  first). One statement; the caller asks for one row more than it shows to know there is a next.
  """
  @spec page_for_profile(String.t(), String.t(), String.t(), keyword()) :: [
          %{
            spacecraft_id: String.t(),
            display_name: String.t(),
            path: String.t(),
            override: override()
          }
        ]
  def page_for_profile(organization_id, mission_id, spacecraft_type_id, opts) do
    limit = Keyword.fetch!(opts, :limit)

    organization_id
    |> profile_overrides(mission_id, spacecraft_type_id, Keyword.get(opts, :spacecraft_id))
    |> after_key(Keyword.get(opts, :after))
    |> order_by([o, s], asc: s.display_name, asc: o.spacecraft_id, asc: o.path)
    |> limit(^limit)
    |> Repo.all()
    |> Enum.map(&profile_override/1)
  end

  @doc """
  How many overrides the active spacecraft pinned to a profile (or one of them) hold, by path
  (`path => count`), in one grouped statement.
  """
  @spec counts_by_path_for_profile(String.t(), String.t(), String.t(), String.t() | nil) :: %{
          String.t() => pos_integer()
        }
  def counts_by_path_for_profile(
        organization_id,
        mission_id,
        spacecraft_type_id,
        spacecraft_id \\ nil
      ) do
    organization_id
    |> profile_overrides(mission_id, spacecraft_type_id, spacecraft_id)
    |> exclude(:select)
    |> group_by([o], o.path)
    |> select([o], {o.path, count()})
    |> Repo.all()
    |> Map.new()
  end

  defp profile_overrides(organization_id, mission_id, spacecraft_type_id, spacecraft_id) do
    from(o in OverrideRow,
      join: s in SpacecraftRow,
      on:
        s.organization_id == o.organization_id and s.mission_id == o.mission_id and
          s.spacecraft_id == o.spacecraft_id,
      where:
        o.organization_id == ^organization_id and o.mission_id == ^mission_id and
          s.lifecycle_state == "active" and s.spacecraft_type_id == ^spacecraft_type_id,
      select: {o, s.display_name}
    )
    |> then(&if(spacecraft_id, do: where(&1, [o], o.spacecraft_id == ^spacecraft_id), else: &1))
  end

  defp after_key(query, nil), do: query

  defp after_key(query, {name, spacecraft_id, path}) do
    where(
      query,
      [o, s],
      fragment(
        "(?, ?, ?) > (?, ?, ?)",
        s.display_name,
        o.spacecraft_id,
        o.path,
        type(^name, :string),
        type(^spacecraft_id, :string),
        type(^path, :string)
      )
    )
  end

  defp profile_override({row, name}),
    do: %{
      spacecraft_id: row.spacecraft_id,
      display_name: name,
      path: row.path,
      override: view(row)
    }

  @doc """
  How many overrides the mission's active spacecraft hold, per profile they are pinned to
  (`profile id => count`), counted in one grouped statement. Spacecraft without a profile are not
  counted (the profile page counts the overrides of the spacecraft on it).
  """
  @spec counts_by_profile(String.t(), String.t()) :: %{String.t() => pos_integer()}
  def counts_by_profile(organization_id, mission_id) do
    from(o in OverrideRow,
      join: s in SpacecraftRow,
      on:
        s.organization_id == o.organization_id and s.mission_id == o.mission_id and
          s.spacecraft_id == o.spacecraft_id,
      where:
        o.organization_id == ^organization_id and o.mission_id == ^mission_id and
          s.lifecycle_state == "active" and not is_nil(s.spacecraft_type_id),
      group_by: s.spacecraft_type_id,
      select: {s.spacecraft_type_id, count()}
    )
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  The distinct values the mission's overrides set at `path`, as text (nil-free): e.g. the catalog
  revisions per-craft overrides pin (D3, #544). One query.
  """
  @spec text_values_at(String.t(), String.t(), String.t()) :: [String.t()]
  def text_values_at(organization_id, mission_id, path) do
    from(o in OverrideRow,
      where:
        o.organization_id == ^organization_id and o.mission_id == ^mission_id and o.path == ^path,
      distinct: true,
      select: fragment("? ->> 'value'", o.value)
    )
    |> Repo.all()
    |> Enum.reject(&is_nil/1)
  end

  @doc "Sets (or replaces) one override."
  @spec put(String.t(), String.t(), String.t(), String.t(), term(), map()) ::
          {:ok, override()} | {:error, term()}
  def put(organization_id, mission_id, spacecraft_id, path, value, attrs \\ %{}) do
    if overridable?(path) do
      row = %OverrideRow{
        organization_id: organization_id,
        mission_id: mission_id,
        spacecraft_id: spacecraft_id,
        path: path,
        value: %{"value" => value},
        reason: Map.get(attrs, :reason),
        set_by: Map.get(attrs, :set_by),
        set_at: DateTime.utc_now()
      }

      row
      |> Repo.insert(
        on_conflict: {:replace, [:value, :reason, :set_by, :set_at]},
        conflict_target: [:mission_id, :spacecraft_id, :path]
      )
      |> case do
        {:ok, row} -> {:ok, view(row)}
        {:error, reason} -> {:error, reason}
      end
    else
      {:error, :path_not_overridable}
    end
  end

  @doc """
  Sets (or replaces) many overrides in one statement: `[%{spacecraft_id, path, value, reason}]`,
  at most one entry per spacecraft and path. A path that may not be overridden is refused as
  `{:error, :path_not_overridable}` with nothing written.
  """
  @spec put_many(String.t(), String.t(), [map()]) :: :ok | {:error, :path_not_overridable}
  def put_many(_organization_id, _mission_id, []), do: :ok

  def put_many(organization_id, mission_id, puts) do
    if Enum.all?(puts, &overridable?(&1.path)) do
      now = DateTime.utc_now()

      puts
      |> Enum.map(fn put ->
        %{
          organization_id: organization_id,
          mission_id: mission_id,
          spacecraft_id: put.spacecraft_id,
          path: put.path,
          value: %{"value" => put.value},
          reason: Map.get(put, :reason),
          set_by: Map.get(put, :set_by),
          set_at: now
        }
      end)
      |> Enum.chunk_every(@insert_chunk)
      |> Enum.each(fn chunk ->
        Repo.insert_all(OverrideRow, chunk,
          on_conflict: {:replace, [:value, :reason, :set_by, :set_at]},
          conflict_target: [:mission_id, :spacecraft_id, :path]
        )
      end)
    else
      {:error, :path_not_overridable}
    end
  end

  @doc "Removes many overrides, `[{spacecraft_id, path}]`, in one statement."
  @spec delete_many(String.t(), String.t(), [{String.t(), String.t()}]) :: :ok
  def delete_many(_organization_id, _mission_id, []), do: :ok

  def delete_many(organization_id, mission_id, pairs) do
    types = %{spacecraft_id: :string, path: :string}

    pairs
    |> Enum.chunk_every(@insert_chunk)
    |> Enum.each(fn chunk ->
      rows = for {spacecraft_id, path} <- chunk, do: %{spacecraft_id: spacecraft_id, path: path}

      OverrideRow
      |> join(:inner, [o], pair in values(rows, types),
        on: o.spacecraft_id == pair.spacecraft_id and o.path == pair.path
      )
      |> where([o], o.organization_id == ^organization_id and o.mission_id == ^mission_id)
      |> Repo.delete_all()
    end)

    :ok
  end

  @doc "Removes one override (reset to the profile value)."
  @spec delete(String.t(), String.t(), String.t(), String.t()) :: :ok
  def delete(organization_id, mission_id, spacecraft_id, path) do
    OverrideRow
    |> where(
      [o],
      o.organization_id == ^organization_id and o.mission_id == ^mission_id and
        o.spacecraft_id == ^spacecraft_id and o.path == ^path
    )
    |> Repo.delete_all()

    :ok
  end

  defp schema_paths do
    for section <- Schema.sections(), field <- section.fields, field.overridable, do: field.path
  end

  defp view(%OverrideRow{} = row) do
    %{
      value: Map.get(row.value || %{}, "value"),
      reason: row.reason,
      set_by: row.set_by,
      set_at: row.set_at
    }
  end
end
