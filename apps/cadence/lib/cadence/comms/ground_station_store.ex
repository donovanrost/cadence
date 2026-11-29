defmodule Cadence.Comms.GroundStationStore do
  @moduledoc """
  Persistence boundary for mission-owned ground stations.
  """

  import Ecto.Query

  alias Cadence.Comms.{GroundStation, GroundStationRow}
  alias Cadence.Listing
  alias Cadence.Missions
  alias Cadence.Persistence.{BulkLookup, JsonDocument}
  alias Cadence.Repo

  @spec persist_ground_station(binary(), GroundStation.t()) ::
          {:ok, GroundStation.t()} | {:error, term()}
  def persist_ground_station(organization_id, %GroundStation{} = ground_station)
      when is_binary(organization_id) do
    with {:ok, scoped_ground_station} <- put_organization_scope(ground_station, organization_id),
         {:ok, _mission} <-
           Missions.fetch_mission(
             scoped_ground_station.organization_id,
             scoped_ground_station.mission_id
           ) do
      with_reference_lock(scoped_ground_station.mission_id, fn ->
        insert_ground_station(scoped_ground_station)
      end)
    end
  end

  defp insert_ground_station(station) do
    changeset = GroundStationRow.changeset(station)

    with :ok <- validate_write(station, nil, changeset),
         {:ok, _row} <-
           Repo.insert(changeset,
             on_conflict: :nothing,
             conflict_target: [:mission_id, :ground_station_id]
           ) do
      fetch_ground_station(station.organization_id, station.mission_id, station.ground_station_id)
    end
  end

  @doc "Checks new or changed reference keys against the mission's other active stations."
  @spec validate_references(GroundStation.t(), GroundStation.t() | nil) ::
          :ok | {:error, [map()]}
  def validate_references(%GroundStation{lifecycle_state: :active} = station, previous) do
    changed = reference_fields(station) -- reference_fields(previous)
    claims = for {path, ref} <- changed, do: %{path: path, ref: ref}

    case reference_holder(station, claims) do
      nil ->
        :ok

      {path, id, name} ->
        {:error,
         [
           %{
             path: path,
             code: :ground_station_ref_used_by_station,
             message: "#{name} already uses this station reference.",
             details: %{ground_station_id: id, ground_station_name: name}
           }
         ]}
    end
  end

  def validate_references(%GroundStation{lifecycle_state: :archived}, _previous), do: :ok

  defp reference_fields(nil), do: []

  defp reference_fields(%GroundStation{} = station) do
    # Compare the metadata we will store, including its JSON string keys and values.
    GroundStation.reference_fields(%GroundStation{
      station
      | metadata: JsonDocument.encode(station.metadata)
    })
  end

  defp reference_holder(_station, []), do: nil

  defp reference_holder(station, claims) do
    types = %{path: :string, ref: :string}

    # Match the resolver's keys. JSONB string equality keeps non-string metadata out,
    # and metadata.code participates only when the station has no model code.
    GroundStationRow
    |> where(
      [row],
      row.organization_id == ^station.organization_id and row.mission_id == ^station.mission_id and
        row.lifecycle_state == "active" and row.ground_station_id != ^station.ground_station_id
    )
    |> join(:inner, [row], claim in values(claims, types),
      on:
        row.ground_station_id == claim.ref or row.code == claim.ref or
          fragment(
            "(coalesce(? -> 'value', ?) -> 'provider_station_ref') = to_jsonb(?::text)",
            row.metadata,
            row.metadata,
            claim.ref
          ) or
          (is_nil(row.code) and
             fragment(
               "(coalesce(? -> 'value', ?) -> 'code') = to_jsonb(?::text)",
               row.metadata,
               row.metadata,
               claim.ref
             ))
    )
    |> order_by([row, claim], asc: claim.path, asc: row.ground_station_id)
    |> limit(1)
    |> select([row, claim], {claim.path, row.ground_station_id, row.display_name})
    |> Repo.one()
  end

  defp validate_write(station, previous, %{valid?: true}),
    do: validate_references(station, previous)

  defp validate_write(_station, _previous, changeset), do: {:error, changeset}

  # Every station write in the mission shares this lock, including archives that release refs.
  # Reuse the apply transaction so a field refusal can be reported by the caller.
  defp with_reference_lock(mission_id, fun) do
    locked = fn ->
      Repo.query!("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))", [
        "ground_station_refs:" <> mission_id
      ])

      fun.()
    end

    if Repo.in_transaction?(), do: locked.(), else: Repo.transact(locked)
  end

  @spec fetch_ground_station(binary(), binary(), binary()) ::
          {:ok, GroundStation.t()} | {:error, term()}
  def fetch_ground_station(organization_id, mission_id, ground_station_id)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(ground_station_id) do
    case Repo.get_by(GroundStationRow,
           organization_id: organization_id,
           mission_id: mission_id,
           ground_station_id: ground_station_id
         ) do
      nil ->
        {:error, :ground_station_not_found}

      %GroundStationRow{lifecycle_state: "archived"} ->
        {:error, :ground_station_not_found}

      %GroundStationRow{} = row ->
        {:ok, GroundStationRow.to_domain(row)}
    end
  end

  @doc "A mission's ground stations; archived ones only with `include_archived: true` (U82)."
  @spec list_ground_stations(binary(), binary(), keyword()) :: [GroundStation.t()]
  def list_ground_stations(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    states =
      if Keyword.get(opts, :include_archived, false), do: ~w(active archived), else: ~w(active)

    GroundStationRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state in ^states
    )
    |> order_by([row], asc: row.display_name, asc: row.ground_station_id)
    |> Repo.all()
    |> Enum.map(&GroundStationRow.to_domain/1)
  end

  @doc "Returns one bounded page of active mission ground stations."
  @spec list_ground_stations_page(binary(), binary(), keyword()) :: Listing.Page.t()
  def list_ground_stations_page(organization_id, mission_id, opts \\ [])
      when is_binary(organization_id) and is_binary(mission_id) and is_list(opts) do
    %{page: page, page_size: page_size, offset: offset} = Listing.page_opts(opts)
    direction = if Keyword.get(opts, :direction) == :desc, do: :desc, else: :asc

    filtered =
      GroundStationRow
      |> where(
        [row],
        row.organization_id == ^organization_id and row.mission_id == ^mission_id and
          row.lifecycle_state == "active"
      )
      |> apply_ground_station_search(Keyword.get(opts, :search))

    items =
      filtered
      |> order_by(^[{direction, :display_name}, {:asc, :ground_station_id}])
      |> limit(^page_size)
      |> offset(^offset)
      |> Repo.all()
      |> Enum.map(&GroundStationRow.to_domain/1)

    %Listing.Page{
      items: items,
      total_count: Repo.aggregate(filtered, :count),
      page: page,
      page_size: page_size
    }
  end

  @doc false
  def fetch_ground_stations(organization_id, mission_id, ids) do
    GroundStationRow
    |> where([row], row.organization_id == ^organization_id and row.mission_id == ^mission_id)
    |> where([row], row.lifecycle_state == "active")
    |> BulkLookup.by_id(:ground_station_id, ids)
    |> Enum.map(&GroundStationRow.to_domain/1)
  end

  @spec update_ground_station(binary(), binary(), binary(), map()) ::
          {:ok, GroundStation.t()} | {:error, term()}
  def update_ground_station(organization_id, mission_id, ground_station_id, attrs)
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(ground_station_id) and is_map(attrs) do
    with_reference_lock(mission_id, fn ->
      update_station(organization_id, mission_id, ground_station_id, attrs)
    end)
  end

  defp update_station(organization_id, mission_id, ground_station_id, attrs) do
    with {:ok, %GroundStation{} = current_ground_station} <-
           fetch_ground_station(organization_id, mission_id, ground_station_id) do
      updated = %GroundStation{
        current_ground_station
        | display_name: Map.get(attrs, :display_name, current_ground_station.display_name),
          code: Map.get(attrs, :code, current_ground_station.code),
          provider: Map.get(attrs, :provider, current_ground_station.provider),
          region: Map.get(attrs, :region, current_ground_station.region),
          metadata: Map.get(attrs, :metadata, current_ground_station.metadata),
          location: Map.get(attrs, :location, current_ground_station.location),
          elevation_mask_deg:
            Map.get(attrs, :elevation_mask_deg, current_ground_station.elevation_mask_deg)
      }

      update_ground_station_row(updated, current_ground_station)
    end
  end

  @spec archive_ground_station(binary(), binary(), binary(), map()) ::
          {:ok, GroundStation.t()} | {:error, term()}
  def archive_ground_station(
        organization_id,
        mission_id,
        ground_station_id,
        metadata_patch \\ %{}
      )
      when is_binary(organization_id) and is_binary(mission_id) and
             is_binary(ground_station_id) and is_map(metadata_patch) do
    with_reference_lock(mission_id, fn ->
      archive_station(organization_id, mission_id, ground_station_id, metadata_patch)
    end)
  end

  defp archive_station(organization_id, mission_id, ground_station_id, metadata_patch) do
    with {:ok, %GroundStation{} = ground_station} <-
           fetch_ground_station(organization_id, mission_id, ground_station_id) do
      archived = %GroundStation{
        ground_station
        | lifecycle_state: :archived,
          metadata:
            ground_station.metadata
            |> Map.merge(metadata_patch)
            |> Map.put("archived_at", DateTime.utc_now())
      }

      update_ground_station_row(archived, ground_station)
    end
  end

  defp update_ground_station_row(%GroundStation{} = ground_station, previous) do
    changeset = GroundStationRow.changeset(ground_station)

    with :ok <- validate_write(ground_station, previous, changeset) do
      {count, _rows} =
        GroundStationRow
        |> where(
          [row],
          row.organization_id == ^ground_station.organization_id and
            row.mission_id == ^ground_station.mission_id and
            row.ground_station_id == ^ground_station.ground_station_id
        )
        |> Repo.update_all(
          set:
            [
              lifecycle_state: Atom.to_string(ground_station.lifecycle_state),
              display_name: ground_station.display_name,
              code: ground_station.code,
              provider: ground_station.provider,
              region: ground_station.region,
              metadata: JsonDocument.wrap_value(ground_station.metadata),
              updated_at: DateTime.utc_now()
            ] ++ GroundStationRow.geometry_columns(ground_station)
        )

      case count do
        1 -> {:ok, ground_station}
        _other -> {:error, :ground_station_not_found}
      end
    end
  end

  defp apply_ground_station_search(query, nil), do: query
  defp apply_ground_station_search(query, ""), do: query

  defp apply_ground_station_search(query, search) when is_binary(search) do
    pattern = "%" <> Listing.escape_like(search) <> "%"

    where(
      query,
      [row],
      ilike(row.display_name, ^pattern) or
        ilike(row.ground_station_id, ^pattern) or
        ilike(row.provider, ^pattern) or
        ilike(row.region, ^pattern)
    )
  end

  defp put_organization_scope(%GroundStation{} = ground_station, organization_id)
       when is_binary(organization_id) and organization_id != "" do
    case ground_station.organization_id do
      nil ->
        {:ok, %GroundStation{ground_station | organization_id: organization_id}}

      ^organization_id ->
        {:ok, ground_station}

      existing_organization_id ->
        {:error,
         {:organization_mission_mismatch, existing_organization_id, organization_id,
          ground_station.mission_id}}
    end
  end
end
