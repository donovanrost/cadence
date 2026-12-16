defmodule Cadence.Workspace.DashboardDefinitions.SettingsStore do
  @moduledoc """
  The dashboard row under a lock, and the writes of one dashboard's sharing state. The settings
  screen's reads are `Cadence.Workspace.Dashboards.Settings`.
  """
  import Ecto.Query
  alias Cadence.Platform.Repo
  alias Cadence.Workspace.DashboardDefinitions.Contracts.DashboardShare
  alias Cadence.Workspace.DashboardDefinitions.DocumentStore.DashboardRow

  def dashboard(org, mission, dashboard),
    do: scoped(DashboardRow, org, mission, dashboard) |> Repo.one()

  def with_dashboard(org, mission, dashboard, lock, callback) when lock in [:read, :write] do
    Repo.transaction(fn ->
      row = scoped(DashboardRow, org, mission, dashboard)
      row = if lock == :write, do: lock(row, "FOR UPDATE"), else: lock(row, "FOR SHARE")

      case Repo.one(row) do
        nil -> Repo.rollback(:unavailable)
        row -> callback.(row)
      end
    end)
  end

  def revoke_share(org, mission, dashboard, id, actor_id \\ nil) do
    share =
      scoped(DashboardShare, org, mission, dashboard)
      |> where([s], s.dashboard_share_id == ^id)
      |> lock("FOR UPDATE")
      |> Repo.one()

    case share do
      nil ->
        {:error, :unavailable}

      %DashboardShare{revoked_at: nil} ->
        share
        |> DashboardShare.changeset(%{revoked_at: DateTime.utc_now(), revoked_by: actor_id})
        |> Repo.update()

      _ ->
        {:error, :conflict}
    end
  end

  defp scoped(schema, org, mission, dashboard),
    do:
      where(
        schema,
        [r],
        r.organization_id == ^org and r.mission_id == ^mission and r.dashboard_id == ^dashboard
      )
end
