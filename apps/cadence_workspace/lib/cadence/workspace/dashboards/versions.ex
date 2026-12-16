defmodule Cadence.Workspace.Dashboards.Versions do
  @moduledoc """
  The versions of a dashboard, and an authorized comparison of two of them. Version documents are
  exposed as pretty JSON for diffing, without authoring metadata. (The legacy page's list and
  staged views went with L8a.)
  """

  alias Cadence.Workspace.DashboardDefinitions

  alias Cadence.Workspace.DashboardDefinitions.Contracts.{
    AuthoringInput,
    Document,
    Version,
    VersionDiff
  }

  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Workspace.Dashboards.Authors

  @doc """
  The dashboard's versions, newest first: `%{version, kind, based_on_version, created_by:
  %{id, name}, created_at, change_summary, current}`. Needs dashboard authorship (the editor's
  history), like the commands it sits beside.
  """
  @spec list(Scope.t(), binary(), binary()) ::
          {:ok, [map()]} | {:error, :forbidden | :invalid_input | :not_found | :unknown}
  def list(%Scope{} = scope, mission, dashboard) do
    with {:ok, current} <- open(scope, mission, dashboard) do
      rows = DashboardDefinitions.list_versions(scope.organization_id, mission, dashboard)
      first = rows |> Enum.map(& &1.version) |> Enum.min(fn -> nil end)
      names = Authors.members(scope.organization_id, Enum.map(rows, & &1.created_by))
      reverted = reverted(scope.organization_id, mission, dashboard)
      current_version = Document.version(current)

      {:ok,
       rows
       |> Enum.map(&version_row(&1, first, names, reverted, current_version))
       |> Enum.sort_by(& &1.version, :desc)}
    end
  rescue
    _exception -> {:error, :unknown}
  end

  @spec compare(Scope.t(), binary(), binary(), pos_integer(), pos_integer()) ::
          {:ok, map()} | {:error, :unavailable}
  def compare(%Scope{} = scope, mission, dashboard, from, to)
      when is_integer(from) and is_integer(to) and from > 0 and to > 0 and from != to do
    with :ok <- authorize(scope, mission),
         {:ok, %Version{document: older}} <-
           DashboardDefinitions.fetch_version(
             scope.organization_id,
             mission,
             dashboard,
             min(from, to)
           ),
         {:ok, %Version{document: newer}} <-
           DashboardDefinitions.fetch_version(
             scope.organization_id,
             mission,
             dashboard,
             max(from, to)
           ) do
      {:ok, comparison(older, newer, %{from: min(from, to), to: max(from, to)})}
    else
      _ -> {:error, :unavailable}
    end
  rescue
    _ -> {:error, :unavailable}
  end

  def compare(_, _, _, _, _), do: {:error, :unavailable}

  defp comparison(older, newer, versions) do
    Map.merge(versions, %{
      version: 1,
      changes: VersionDiff.changes(older, newer),
      from_json: json(older),
      to_json: json(newer)
    })
  end

  defp json(%Document{} = document) do
    document
    |> Document.to_map()
    |> Map.drop([:metadata, "metadata"])
    |> Jason.encode!(pretty: true)
  end

  defp authorize(scope, mission) do
    Policy.authorize(scope, :operate_mission, %{
      organization_id: scope.organization_id,
      mission_id: mission
    })
  end

  defp open(scope, mission, dashboard) do
    with :ok <- DashboardDefinitions.authorize_authoring(scope, mission),
         true <- AuthoringInput.id?(dashboard) || {:error, :invalid_input},
         {:ok, document} <-
           DashboardDefinitions.fetch_document_for_mode(
             scope.organization_id,
             mission,
             dashboard,
             :edit
           ),
         true <-
           (document.organization_id == scope.organization_id and document.mission_id == mission and
              document.dashboard_id == dashboard) || {:error, :not_found} do
      {:ok, document}
    else
      {:error, reason} when reason in [:forbidden, :invalid_input, :not_found] ->
        {:error, reason}

      {:error, code} when code in [:dashboard_not_found, :dashboard_archived] ->
        {:error, :not_found}

      _other ->
        {:error, :unknown}
    end
  end

  # The first version is "create"; a revert names the version it restored. Every version is
  # published at once (CurrentVersions), which overwrites snapshot_kind with :publish, so a revert
  # is known from its lifecycle event.
  defp version_row(%Version{} = row, first, names, reverted, current) do
    %{
      version: row.version,
      kind: kind(row, first, reverted),
      based_on_version: row.based_on_version,
      created_by: Authors.person(names, row.created_by),
      created_at: row.inserted_at,
      change_summary: row.change_summary,
      current: row.version == current
    }
  end

  defp kind(%Version{version: version}, version, _reverted), do: "create"

  defp kind(%Version{} = row, _first, reverted),
    do:
      if(row.snapshot_kind == :revert or MapSet.member?(reverted, row.version),
        do: "revert",
        else: "save"
      )

  defp reverted(organization_id, mission, dashboard) do
    for event <- DashboardDefinitions.list_lifecycle_events(organization_id, mission, dashboard),
        to_string(event.event_type) == "reverted",
        version = (event.payload || %{})["reverted_version"],
        is_integer(version),
        into: MapSet.new(),
        do: version
  end
end
