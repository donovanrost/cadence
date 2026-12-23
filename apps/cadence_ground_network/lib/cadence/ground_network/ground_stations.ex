defmodule Cadence.GroundNetwork.GroundStations do
  @moduledoc """
  Ground stations: a mission's stations, their availability windows and how a provider's station
  reference resolves to one.

  The top module of the GroundStations feature. Other layers ask it; the stores behind it are
  internal. `Contracts.GroundStation` and `Contracts.StationRefs` are the value types.
  """

  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.Contracts.StationRefs
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore
  alias Cadence.GroundNetwork.GroundStations.StationAvailability
  alias Cadence.GroundNetwork.GroundStations.StationAvailability.ProviderReports
  alias Cadence.GroundNetwork.GroundStations.StationCode
  alias Cadence.GroundNetwork.GroundStations.StationLocations
  alias Cadence.Platform.Auth.Contracts.Scope

  @doc "A mission's station refs resolved to stations: the index `Contracts.StationRefs.resolve/2` reads."
  @spec station_ref_index(binary(), binary()) :: StationRefs.index()
  def station_ref_index(organization_id, mission_id),
    do:
      organization_id
      |> GroundStationStore.list_ground_stations(mission_id)
      |> StationRefs.build()

  @doc "`station_ref_index/2` for several missions in one read: `%{mission_id => index}` (a mission without stations has an empty index)."
  @spec station_ref_indexes(binary(), [binary()]) :: %{binary() => StationRefs.index()}
  def station_ref_indexes(organization_id, mission_ids) do
    by_mission =
      organization_id
      |> GroundStationStore.list_ground_stations_in(mission_ids)
      |> Enum.group_by(& &1.mission_id)

    Map.new(mission_ids, fn id -> {id, StationRefs.build(Map.get(by_mission, id, []))} end)
  end

  @doc "A mission's ground stations; archived ones only with `include_archived: true` (U82)."
  @spec list_ground_stations(binary(), binary(), keyword()) :: [GroundStation.t()]
  def list_ground_stations(organization_id, mission_id, opts \\ []),
    do: GroundStationStore.list_ground_stations(organization_id, mission_id, opts)

  @doc "One ground station."
  @spec fetch_ground_station(binary(), binary(), binary()) ::
          {:ok, GroundStation.t()} | {:error, term()}
  def fetch_ground_station(organization_id, mission_id, ground_station_id),
    do: GroundStationStore.fetch_ground_station(organization_id, mission_id, ground_station_id)

  @doc "Blocking (outage/maintenance) windows overlapping `[from, to]`, by station id."
  @spec blocking_windows(String.t(), String.t(), DateTime.t(), DateTime.t()) :: %{
          String.t() => [map()]
        }
  def blocking_windows(organization_id, mission_id, from, to),
    do: StationAvailability.blocking_windows(organization_id, mission_id, from, to)

  @doc "The station windows the planner must respect in `[from, to)`."
  @spec planning_windows(String.t(), String.t(), DateTime.t(), DateTime.t()) :: %{
          String.t() => [map()]
        }
  def planning_windows(organization_id, mission_id, from, to),
    do: StationAvailability.planning_windows(organization_id, mission_id, from, to)

  @doc "Whether any of `windows` overlaps `[starts_at, ends_at)`."
  @spec windows_overlap?([map()], DateTime.t(), DateTime.t()) :: map() | nil
  def windows_overlap?(windows, starts_at, ends_at),
    do: StationAvailability.overlaps?(windows, starts_at, ends_at)

  @doc "A station's derived availability at `at`."
  @spec station_status(Scope.t(), String.t(), String.t() | :all, DateTime.t()) ::
          {:ok, map() | [map()]} | {:error, term()}
  def station_status(scope, mission_id, station, at \\ DateTime.utc_now()),
    do: StationAvailability.status(scope, mission_id, station, at)

  @doc "A station's availability windows in `[from, to)`."
  @spec station_windows(Scope.t(), String.t(), String.t() | :all, DateTime.t(), DateTime.t()) ::
          {:ok, [map()]} | {:error, term()}
  def station_windows(scope, mission_id, station, from, to),
    do: StationAvailability.windows(scope, mission_id, station, from, to)

  @doc "Schedules maintenance or declares an outage/degradation. `attrs`: kind, starts_at, ends_at | eta, reason, detail."
  @spec schedule_station_window(Scope.t(), String.t(), String.t(), map()) ::
          {:ok, map()} | {:error, term()}
  def schedule_station_window(scope, mission_id, station_id, attrs),
    do: StationAvailability.schedule(scope, mission_id, station_id, attrs)

  @doc "Clear an availability window."
  @spec clear_station_window(Scope.t(), String.t(), String.t(), String.t() | nil) ::
          {:ok, map()} | {:error, term()}
  def clear_station_window(scope, mission_id, window_id, reason \\ nil),
    do: StationAvailability.clear(scope, mission_id, window_id, reason)

  @doc "Reconcile a provider's reported station availability."
  @spec sync_provider_reports(String.t(), String.t(), String.t(), [map()]) ::
          {:ok, %{recorded: non_neg_integer(), cleared: non_neg_integer()}}
          | {:error, :invalid_provider_inventory}
  def sync_provider_reports(organization_id, mission_id, provider_id, stations),
    do: ProviderReports.sync(organization_id, mission_id, provider_id, stations)

  @doc "Record the station locations a provider reported."
  @spec record_provider_reports(String.t(), String.t(), String.t(), [map()], DateTime.t()) ::
          {:ok, %{recorded: non_neg_integer(), cleared: non_neg_integer()}}
          | {:error, :invalid_provider_inventory}
  def record_provider_reports(organization_id, mission_id, provider_id, stations, synced_at),
    do:
      StationLocations.record_provider_reports(
        organization_id,
        mission_id,
        provider_id,
        stations,
        synced_at
      )

  @doc "The suggestion for `name` given the mission's confirmed codes; nil when the name has no letters."
  @spec suggest_station_code(String.t() | nil, Enumerable.t()) :: String.t() | nil
  def suggest_station_code(name, taken), do: StationCode.suggest(name, taken)
end
