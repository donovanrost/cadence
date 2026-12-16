defmodule Cadence.Workspace.DashboardDefinitions.Playlists do
  @moduledoc """
  Dashboard playlists: ordered sets of the mission's dashboards for rotation and wallboards.

  All reads are organization and mission scoped. A playlist may only name dashboards that exist
  in its mission.
  """

  import Ecto.Query

  alias Cadence.Boundary.Ids
  alias Cadence.Platform.Repo
  alias Cadence.Workspace.DashboardDefinitions.Contracts.DashboardPlaylist
  alias Cadence.Workspace.DashboardDefinitions.DocumentStore

  @spec create_playlist(binary(), binary(), map(), keyword()) ::
          {:ok, DashboardPlaylist.t()} | {:error, term()}
  def create_playlist(organization_id, mission_id, attrs, opts \\ []) do
    dashboard_ids = attrs["dashboard_ids"] || attrs[:dashboard_ids] || []

    with :ok <- validate_playlist_dashboards(organization_id, mission_id, dashboard_ids) do
      %DashboardPlaylist{}
      |> DashboardPlaylist.changeset(%{
        dashboard_playlist_id: Ids.new("dashboard_playlist"),
        organization_id: organization_id,
        mission_id: mission_id,
        name: attrs["name"] || attrs[:name],
        description: attrs["description"] || attrs[:description],
        dashboard_ids: dashboard_ids,
        dwell_seconds: attrs["dwell_seconds"] || attrs[:dwell_seconds] || 30,
        wallboard_mode: attrs["wallboard_mode"] || attrs[:wallboard_mode] || false,
        created_by: Keyword.get(opts, :created_by),
        updated_by: Keyword.get(opts, :created_by)
      })
      |> Repo.insert()
    end
  end

  @spec list_playlists(binary(), binary()) :: [DashboardPlaylist.t()]
  def list_playlists(organization_id, mission_id) do
    DashboardPlaylist
    |> where(
      [playlist],
      playlist.organization_id == ^organization_id and playlist.mission_id == ^mission_id
    )
    |> order_by([playlist], asc: playlist.name)
    |> Repo.all()
  end

  @spec fetch_playlist(binary(), binary(), binary()) ::
          {:ok, DashboardPlaylist.t()} | {:error, :dashboard_playlist_not_found}
  def fetch_playlist(organization_id, mission_id, playlist_id) do
    case Repo.get_by(DashboardPlaylist,
           dashboard_playlist_id: playlist_id,
           organization_id: organization_id,
           mission_id: mission_id
         ) do
      %DashboardPlaylist{} = playlist -> {:ok, playlist}
      nil -> {:error, :dashboard_playlist_not_found}
    end
  end

  defp validate_playlist_dashboards(organization_id, mission_id, dashboard_ids)
       when is_list(dashboard_ids) and dashboard_ids != [] do
    available_ids =
      organization_id
      |> DocumentStore.list_dashboard_summaries(mission_id)
      |> Enum.map(& &1.dashboard_id)
      |> MapSet.new()

    if Enum.all?(dashboard_ids, &MapSet.member?(available_ids, &1)),
      do: :ok,
      else: {:error, :playlist_contains_unknown_dashboard}
  end

  defp validate_playlist_dashboards(_organization_id, _mission_id, _dashboard_ids),
    do: {:error, :playlist_requires_dashboard}
end
