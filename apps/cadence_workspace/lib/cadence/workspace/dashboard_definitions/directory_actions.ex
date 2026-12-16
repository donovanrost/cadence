defmodule Cadence.Workspace.DashboardDefinitions.DirectoryActions do
  @moduledoc """
  Scoped dashboard directory commands; frontend loading never grants authority.

  Any mission operator can star a dashboard for themselves. Archiving, restoring
  and duplicating change shared dashboards, so they need dashboard authorship.
  """
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Policy
  alias Cadence.Workspace.DashboardDefinitions.Documents
  alias Cadence.Workspace.DashboardDefinitions.UserPreferences

  @doc """
  Runs one directory command. `opts` carries `publish_readiness:` (see `CurrentVersions`):
  duplicating a dashboard publishes its first version.
  """
  def execute(
        %Scope{organization_id: org, mission_id: scoped, user: %{user_id: user}} = scope,
        mission,
        event,
        input,
        opts
      )
      when is_binary(org) and org != "" and is_binary(mission) and mission != "" and
             is_binary(user) and user != "" and (is_nil(scoped) or scoped == mission) do
    with :ok <-
           Policy.authorize(scope, :operate_mission, %{organization_id: org, mission_id: mission}) do
      command(scope, mission, event, input, opts)
    end
  end

  def execute(_scope, _mission, _event, _input, _opts), do: {:error, :forbidden}

  defp command(
         scope,
         mission,
         "star",
         %{"dashboard_id" => id, "starred" => starred} = input,
         _opts
       )
       when map_size(input) == 2 and is_binary(id) and byte_size(id) in 1..256 and
              is_boolean(starred) do
    case UserPreferences.set_starred(
           scope.organization_id,
           mission,
           scope.user.user_id,
           id,
           starred,
           []
         ) do
      {:ok, preference} -> {:ok, %{dashboard_id: id, starred: preference.starred}}
      error -> error
    end
  end

  defp command(scope, mission, event, %{"dashboard_id" => id} = input, _opts)
       when event in ~w(archive restore) and map_size(input) == 1 and is_binary(id) and
              byte_size(id) in 1..256 do
    with :ok <- authorize_author(scope, mission),
         :ok <- lifecycle(event, scope, mission, id) do
      {:ok, %{dashboard_id: id, archived: event == "archive"}}
    end
  end

  defp command(scope, mission, "duplicate", %{"dashboard_id" => id, "name" => name} = input, opts)
       when map_size(input) == 2 and is_binary(id) and byte_size(id) in 1..256 and
              is_binary(name) do
    name = String.trim(name)

    with true <- name != "" and byte_size(name) <= 512,
         :ok <- authorize_author(scope, mission),
         {:ok, created} <-
           Documents.clone(scope.organization_id, mission, id,
             name: name,
             actor_id: scope.user.user_id,
             publish_readiness: Keyword.fetch!(opts, :publish_readiness)
           ) do
      {:ok, %{dashboard_id: created.dashboard_id}}
    else
      false -> {:error, :invalid_name}
      error -> error
    end
  end

  defp command(_scope, _mission, _event, _input, _opts), do: {:error, :invalid_request}

  defp lifecycle("archive", scope, mission, id),
    do: Documents.archive(scope.organization_id, mission, id, actor_id: scope.user.user_id)

  defp lifecycle("restore", scope, mission, id),
    do: Documents.restore(scope.organization_id, mission, id, actor_id: scope.user.user_id)

  defp authorize_author(scope, mission),
    do:
      Policy.authorize(scope, :author_dashboards, %{
        organization_id: scope.organization_id,
        mission_id: mission
      })
end
