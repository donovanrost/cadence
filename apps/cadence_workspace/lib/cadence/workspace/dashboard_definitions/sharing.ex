defmodule Cadence.Workspace.DashboardDefinitions.Sharing do
  @moduledoc """
  Durable sharing for dashboards: share links, frozen snapshots and export deployments.

  All reads are organization and mission scoped. A share is active until it is revoked or
  expires; a snapshot freezes the dashboard's definition at a version (and optionally a time
  window) and keeps a tombstone when deleted.
  """

  import Ecto.Query

  alias Cadence.Workspace.DashboardDefinitions.Contracts.{
    DashboardShare,
    DashboardSnapshot,
    Document
  }

  alias Cadence.Workspace.DashboardDefinitions.{DashboardDeployment, DocumentStore}

  alias Cadence.Boundary.Ids
  alias Cadence.Platform.Repo

  @runtime_context_keys ~w(
    spacecraft_id scope_kind scope_id time_mode time_axis from to replay_run_id realm data_view
    data_source_id source_binding_id limit_mode selected_target selected_id
  )

  @spec record_deployment(binary(), binary(), Document.t(), binary(), binary(), keyword()) ::
          {:ok, DashboardDeployment.t()} | {:error, term()}
  def record_deployment(
        organization_id,
        mission_id,
        %Document{} = document,
        artifact,
        environment,
        opts \\ []
      )
      when is_binary(artifact) and is_binary(environment) do
    with :ok <- validate_document_scope(document, organization_id, mission_id),
         {:ok, _persisted} <-
           DocumentStore.fetch_document(organization_id, mission_id, document.dashboard_id) do
      %DashboardDeployment{}
      |> DashboardDeployment.changeset(%{
        dashboard_deployment_id: Ids.new("dashboard_deployment"),
        organization_id: organization_id,
        mission_id: mission_id,
        dashboard_id: document.dashboard_id,
        dashboard_version: Document.version(document),
        environment: environment,
        artifact_digest: :crypto.hash(:sha256, artifact) |> Base.encode16(case: :lower),
        status: Keyword.get(opts, :status, "exported"),
        created_by: Keyword.get(opts, :created_by)
      })
      |> Repo.insert()
    end
  end

  @spec create_share(binary(), binary(), binary(), map(), keyword()) ::
          {:ok, DashboardShare.t()} | {:error, term()}
  def create_share(organization_id, mission_id, dashboard_id, runtime_context, opts \\ []) do
    with {:ok, _document} <-
           DocumentStore.fetch_document(organization_id, mission_id, dashboard_id) do
      attrs = %{
        dashboard_share_id: Ids.new("dashboard_share"),
        organization_id: organization_id,
        mission_id: mission_id,
        dashboard_id: dashboard_id,
        created_by: Keyword.get(opts, :created_by),
        access_policy: "mission_member",
        data_visibility: Keyword.get(opts, :data_visibility, "authorized_runtime_data"),
        runtime_context: normalize_runtime_context(runtime_context),
        expires_at: share_expiration(opts)
      }

      %DashboardShare{}
      |> DashboardShare.changeset(attrs)
      |> Repo.insert()
    end
  end

  @spec fetch_active_share(binary(), binary(), binary()) ::
          {:ok, DashboardShare.t()}
          | {:error, :dashboard_share_not_found | :dashboard_share_inactive}
  def fetch_active_share(organization_id, mission_id, share_id) do
    case Repo.get_by(DashboardShare,
           dashboard_share_id: share_id,
           organization_id: organization_id,
           mission_id: mission_id
         ) do
      %DashboardShare{} = share ->
        if active_share?(share), do: {:ok, share}, else: {:error, :dashboard_share_inactive}

      nil ->
        {:error, :dashboard_share_not_found}
    end
  end

  @spec revoke_share(binary(), binary(), binary()) ::
          {:ok, DashboardShare.t()} | {:error, :dashboard_share_not_found | Ecto.Changeset.t()}
  def revoke_share(organization_id, mission_id, share_id) do
    case Repo.get_by(DashboardShare,
           dashboard_share_id: share_id,
           organization_id: organization_id,
           mission_id: mission_id
         ) do
      %DashboardShare{} = share ->
        share
        |> DashboardShare.changeset(%{revoked_at: DateTime.utc_now()})
        |> Repo.update()

      nil ->
        {:error, :dashboard_share_not_found}
    end
  end

  @spec create_snapshot(binary(), binary(), Document.t(), map(), keyword()) ::
          {:ok, DashboardSnapshot.t()} | {:error, term()}
  def create_snapshot(organization_id, mission_id, %Document{} = document, runtime_context, opts) do
    with :ok <- validate_document_scope(document, organization_id, mission_id),
         {:ok, _persisted} <-
           DocumentStore.fetch_document(organization_id, mission_id, document.dashboard_id) do
      context = normalize_runtime_context(runtime_context)

      attrs = %{
        dashboard_snapshot_id: Ids.new("dashboard_snapshot"),
        organization_id: organization_id,
        mission_id: mission_id,
        dashboard_id: document.dashboard_id,
        dashboard_version: Document.version(document),
        created_by: Keyword.get(opts, :created_by),
        runtime_context: context,
        data_semantics: snapshot_data_semantics(context),
        data_visibility: Keyword.get(opts, :data_visibility, "authorized_runtime_data"),
        document: Document.to_map(document)
      }

      %DashboardSnapshot{}
      |> DashboardSnapshot.changeset(attrs)
      |> Repo.insert()
    end
  end

  @spec list_snapshots(binary(), binary(), binary()) :: [DashboardSnapshot.t()]
  def list_snapshots(organization_id, mission_id, dashboard_id) do
    DashboardSnapshot
    |> where(
      [snapshot],
      snapshot.organization_id == ^organization_id and snapshot.mission_id == ^mission_id and
        snapshot.dashboard_id == ^dashboard_id and is_nil(snapshot.deleted_at)
    )
    |> order_by([snapshot], desc: snapshot.inserted_at)
    |> Repo.all()
  end

  @spec fetch_snapshot(binary(), binary(), binary()) ::
          {:ok, DashboardSnapshot.t()}
          | {:error, :dashboard_snapshot_not_found | :dashboard_snapshot_deleted}
  def fetch_snapshot(organization_id, mission_id, snapshot_id) do
    case Repo.get_by(DashboardSnapshot,
           dashboard_snapshot_id: snapshot_id,
           organization_id: organization_id,
           mission_id: mission_id
         ) do
      # A deleted snapshot's tombstone (Q6): its link says it was deleted.
      %DashboardSnapshot{deleted_at: %DateTime{}} -> {:error, :dashboard_snapshot_deleted}
      %DashboardSnapshot{} = snapshot -> {:ok, snapshot}
      nil -> {:error, :dashboard_snapshot_not_found}
    end
  end

  @spec normalize_runtime_context(map()) :: map()
  def normalize_runtime_context(context) when is_map(context) do
    context
    |> Enum.map(fn {key, value} -> {to_string(key), value} end)
    |> Map.new()
    |> Map.take(@runtime_context_keys)
    |> Enum.reject(fn {_key, value} -> value in [nil, ""] end)
    |> Map.new()
  end

  def normalize_runtime_context(_context), do: %{}

  defp active_share?(share) do
    is_nil(share.revoked_at) and
      (is_nil(share.expires_at) or DateTime.compare(share.expires_at, DateTime.utc_now()) == :gt)
  end

  defp share_expiration(opts) do
    case Keyword.get(opts, :expires_in_hours) do
      hours when is_integer(hours) and hours > 0 ->
        DateTime.add(DateTime.utc_now(), hours * 60 * 60, :second)

      _none ->
        nil
    end
  end

  defp snapshot_data_semantics(context) do
    if is_binary(context["from"]) and is_binary(context["to"]),
      do: "frozen_time_window",
      else: "definition_at_version_current_data"
  end

  defp validate_document_scope(%Document{} = document, organization_id, mission_id) do
    if document.organization_id == organization_id and document.mission_id == mission_id,
      do: :ok,
      else: {:error, :dashboard_scope_mismatch}
  end
end
