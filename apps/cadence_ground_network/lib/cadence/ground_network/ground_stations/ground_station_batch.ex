defmodule Cadence.GroundNetwork.GroundStations.GroundStationBatch do
  @moduledoc """
  Many ground stations at once, in a fixed number of statements (QA-13001): what a change set does
  to a run of stations. The one-station writers in `GroundStationStore` stay for the callers that
  touch one.

  `validate_references/3` is `GroundStationStore.validate_references/2` for a run of changes: the
  mission's other stations are read once, and a change sees what the ones before it in the run
  would have written, so the verdicts are the ones a one-by-one run gives. `insert/2` and
  `update/2` write the rows in one statement per chunk.

  Callers run these inside the change-set transaction.
  """

  import Ecto.Query

  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.{GroundStationRow, GroundStationStore}
  alias Cadence.Platform.{JsonDocument, Repo}

  # 15 columns a row stay far under Postgres' 65,535 parameters.
  @chunk 1_000

  @columns ~w(ground_station_id organization_id mission_id lifecycle_state display_name code
              provider region metadata latitude_deg longitude_deg height_m elevation_mask_deg)a
  @replaced ~w(lifecycle_state display_name code provider region metadata latitude_deg
               longitude_deg height_m elevation_mask_deg updated_at)a

  @typedoc """
  One change of the run, in order. `check` is `:put` (a station that must hold its reference keys),
  `:remove` (an archive: it stops holding them) or `:skip` (refused or checked elsewhere: the run
  goes on as if it never happened).
  """
  @type change :: %{
          required(:id) => binary(),
          required(:check) => :put | :remove | :skip,
          required(:station) => GroundStation.t() | nil,
          required(:previous) => GroundStation.t() | nil
        }

  @doc """
  The verdict of `GroundStationStore.validate_references/2` for each change, in order.
  """
  @spec validate_references(binary(), binary(), [change()]) :: [:ok | {:error, [map()]}]
  def validate_references(organization_id, mission_id, changes) do
    ids = Enum.map(changes, & &1.id)
    refs = changes |> Enum.flat_map(&claims/1) |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

    index =
      {organization_id, mission_id}
      |> others(refs, ids)
      |> Enum.concat(for %{previous: %GroundStation{} = previous} <- changes, do: previous)
      |> Enum.reduce(%{}, &add_keys(&2, &1))

    changes |> Enum.map_reduce(index, &verdict/2) |> elem(0)
  end

  # The active stations outside the run that answer to any claimed reference. The run's own
  # stations are tracked in memory, because an earlier change may have moved their keys.
  defp others(_scope, [], _ids), do: []

  defp others({organization_id, mission_id}, refs, ids) do
    GroundStationRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.lifecycle_state == "active" and row.ground_station_id not in ^ids
    )
    |> where(
      [row],
      row.ground_station_id in ^refs or row.code in ^refs or
        fragment(
          "(coalesce(? -> 'value', ?) ->> 'provider_station_ref') = ANY(?)",
          row.metadata,
          row.metadata,
          type(^refs, {:array, :string})
        ) or
        (is_nil(row.code) and
           fragment(
             "(coalesce(? -> 'value', ?) ->> 'code') = ANY(?)",
             row.metadata,
             row.metadata,
             type(^refs, {:array, :string})
           ))
    )
    |> select([row], %{
      ground_station_id: row.ground_station_id,
      display_name: row.display_name,
      code: row.code,
      metadata: row.metadata
    })
    |> Repo.all()
    |> Enum.map(&%{&1 | metadata: JsonDocument.unwrap_value(&1.metadata)})
  end

  defp verdict(%{check: :skip}, index), do: {:ok, index}

  defp verdict(%{check: :remove, previous: previous, id: id}, index),
    do: {:ok, drop(index, previous, id)}

  defp verdict(
         %{check: :put, station: %GroundStation{lifecycle_state: :archived}} = change,
         index
       ),
       do: {:ok, put(index, change)}

  defp verdict(%{check: :put, station: station} = change, index) do
    case holder(index, station, claims(change)) do
      nil ->
        {:ok, put(index, change)}

      {path, id, name} ->
        {{:error,
          [
            %{
              path: path,
              code: :ground_station_ref_used_by_station,
              message: "#{name} already uses this station reference.",
              details: %{ground_station_id: id, ground_station_name: name}
            }
          ]}, index}
    end
  end

  # The first claim (by path) some other station answers to, and that station (lowest id).
  defp holder(index, station, claims) do
    claims
    |> Enum.sort()
    |> Enum.find_value(fn {path, ref} ->
      index
      |> Map.get(ref, %{})
      |> Map.delete(station.ground_station_id)
      |> Enum.min_by(&elem(&1, 0), fn -> nil end)
      |> case do
        nil -> nil
        {id, name} -> {path, id, name}
      end
    end)
  end

  defp claims(%{check: :put, station: station, previous: previous}) do
    reference_fields(station) -- reference_fields(previous)
  end

  defp claims(_change), do: []

  # Compare the metadata we will store, including its JSON string keys and values.
  defp reference_fields(nil), do: []

  defp reference_fields(%GroundStation{} = station) do
    GroundStation.reference_fields(%GroundStation{
      station
      | metadata: JsonDocument.encode(station.metadata)
    })
  end

  defp put(index, %{station: station, previous: previous, id: id}),
    do: index |> drop(previous, id) |> add_keys(station)

  defp drop(index, nil, _id), do: index

  defp drop(index, previous, id) do
    Enum.reduce(keys(previous), index, fn key, index ->
      holders = index |> Map.get(key, %{}) |> Map.delete(id)
      if holders == %{}, do: Map.delete(index, key), else: Map.put(index, key, holders)
    end)
  end

  defp add_keys(index, station) do
    Enum.reduce(keys(station), index, fn key, index ->
      Map.update(
        index,
        key,
        %{station.ground_station_id => station.display_name},
        &Map.put(&1, station.ground_station_id, station.display_name)
      )
    end)
  end

  # What the resolver matches a station by: its id, its code, its provider reference, and its
  # metadata code while it has no code of its own.
  defp keys(station) do
    metadata = encoded(station.metadata)

    [
      station.ground_station_id,
      station.code,
      metadata["provider_station_ref"],
      if(is_nil(station.code), do: metadata["code"])
    ]
    |> Enum.filter(&(is_binary(&1) and &1 != ""))
    |> Enum.uniq()
  end

  defp encoded(%{} = metadata), do: JsonDocument.encode(metadata)
  defp encoded(_metadata), do: %{}

  @doc """
  Inserts new stations and returns them as stored. An id that already holds a row keeps it
  (`on_conflict: :nothing`); a station not found afterwards is `{:error, :ground_station_not_found}`.
  """
  @spec insert(binary(), binary(), [GroundStation.t()]) ::
          {:ok, %{binary() => GroundStation.t()}} | {:error, term()}
  def insert(_organization_id, _mission_id, []), do: {:ok, %{}}

  def insert(organization_id, mission_id, stations) do
    now = DateTime.utc_now()

    stations
    |> Enum.map(&row(&1, now))
    |> Enum.chunk_every(@chunk)
    |> Enum.each(fn chunk ->
      Repo.insert_all(GroundStationRow, chunk,
        on_conflict: :nothing,
        conflict_target: [:mission_id, :ground_station_id]
      )
    end)

    stored =
      organization_id
      |> GroundStationStore.fetch_ground_stations(
        mission_id,
        Enum.map(stations, & &1.ground_station_id)
      )
      |> Map.new(&{&1.ground_station_id, &1})

    if Enum.all?(stations, &Map.has_key?(stored, &1.ground_station_id)),
      do: {:ok, stored},
      else: {:error, :ground_station_not_found}
  end

  @doc """
  Sets the columns of existing stations (an edit, or an archive: the `lifecycle_state` is part of
  the station) in one statement per chunk, as `GroundStationStore.update_ground_station/4` does
  for one.
  """
  @spec update([GroundStation.t()]) :: :ok
  def update([]), do: :ok

  def update(stations) do
    now = DateTime.utc_now()

    stations
    |> Enum.map(&row(&1, now))
    |> Enum.chunk_every(@chunk)
    |> Enum.each(fn chunk ->
      Repo.insert_all(GroundStationRow, chunk,
        on_conflict: {:replace, @replaced},
        conflict_target: [:mission_id, :ground_station_id]
      )
    end)
  end

  defp row(station, now) do
    row = station |> GroundStationRow.changeset() |> Ecto.Changeset.apply_changes()

    row
    |> Map.take(@columns)
    |> Map.merge(%{inserted_at: now, updated_at: now})
  end
end
