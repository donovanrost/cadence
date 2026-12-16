defmodule Cadence.Workspace.Dashboards.Settings do
  @moduledoc "Authorized persisted settings and bounded sharing metadata, independent of frontend delivery."

  import Ecto.Query

  alias Cadence.Workspace.DashboardDefinitions

  alias Cadence.Workspace.DashboardDefinitions.Contracts.{
    AuthoringDefaults,
    AuthoringInput,
    DashboardShare,
    DashboardSnapshot,
    Document,
    SettingsInput
  }

  alias Cadence.Platform.Repo
  alias Cadence.Workspace.DashboardDefinitions.DashboardDeployment
  alias Cadence.Workspace.DashboardDefinitions.DocumentStore.DashboardRow
  alias Cadence.Workspace.Dashboards.Authors

  def load(scope, mission, dashboard, params \\ %{}) do
    with :ok <- DashboardDefinitions.authorize_authoring(scope, mission),
         true <- AuthoringInput.id?(dashboard),
         {:ok, query} <- SettingsInput.query(params),
         {:ok, _} <-
           DashboardDefinitions.fetch_document(scope.organization_id, mission, dashboard) do
      with_settings_snapshot(
        scope.organization_id,
        mission,
        dashboard,
        fn snapshot ->
          project(snapshot, query)
        end
      )
    else
      _ -> {:error, :unavailable}
    end
  rescue
    _ -> {:error, :unavailable}
  catch
    _, _ -> {:error, :unavailable}
  end

  defp project(snapshot, query) do
    document = snapshot.document
    tags = Map.get(document.metadata, "tags", Map.get(document.metadata, :tags, []))

    with true <- valid_document?(snapshot, document, tags),
         {:ok, defaults} <- AuthoringDefaults.encode(document.defaults) do
      model(snapshot, document, tags, defaults, query)
    else
      _ -> Repo.rollback(:unavailable)
    end
  end

  defp valid_document?(snapshot, document, tags) do
    same_document?(snapshot, document) and
      SettingsInput.version?(snapshot.latest_version) and
      SettingsInput.version?(snapshot.lock_version) and
      SettingsInput.text?(document.name, 120, false) and
      SettingsInput.text?(document.description || "", 500, true) and SettingsInput.tags?(tags)
  end

  defp same_document?(snapshot, document) do
    document.organization_id == snapshot.organization_id and
      document.mission_id == snapshot.mission_id and
      document.dashboard_id == snapshot.dashboard_id and
      Document.version(document) == snapshot.latest_version
  end

  defp model(snapshot, document, tags, defaults, query) do
    org = snapshot.organization_id
    mission = snapshot.mission_id
    dashboard = snapshot.dashboard_id
    now = DateTime.utc_now()

    %{
      version: 1,
      organization_id: org,
      mission_id: mission,
      dashboard_id: dashboard,
      name: document.name,
      description: document.description || "",
      tags: tags,
      defaults_json: defaults,
      document_version: snapshot.latest_version,
      revision: snapshot.lock_version,
      published_version: snapshot.published_version,
      lifecycle: snapshot.lifecycle_state,
      loaded_at: timestamp(now),
      query: query,
      shares:
        org
        |> shares(mission, dashboard, query["after_share"])
        |> project_page(&share(&1, now))
        |> with_creators(org),
      snapshots:
        org
        |> snapshots(mission, dashboard, query["after_snapshot"])
        |> project_page(&snapshot/1)
        |> with_creators(org),
      deployments:
        org
        |> deployments(mission, dashboard, query["after_deployment"])
        |> project_page(&deployment/1)
    }
  end

  defp share(share, now) do
    state =
      cond do
        share.revoked_at -> "revoked"
        share.expires_at && DateTime.compare(share.expires_at, now) != :gt -> "expired"
        true -> "active"
      end

    %{
      id: share.id,
      data_visibility: share.data_visibility,
      state: state,
      expires_at: timestamp(share.expires_at),
      created_at: timestamp(share.created_at),
      created_by: share.created_by,
      revoked_by: share.revoked_by
    }
  end

  # D16: the frozen window, or null for a snapshot taken without one (before Q5), never a guess.
  defp snapshot(snapshot) do
    context = snapshot.runtime_context || %{}

    window =
      if snapshot.data_semantics == "frozen_time_window" and is_binary(context["from"]) and
           is_binary(context["to"]),
         do: %{from: context["from"], to: context["to"]}

    snapshot
    |> Map.delete(:runtime_context)
    |> Map.merge(%{created_at: timestamp(snapshot.created_at), window: window})
  end

  # D14-D16: who made a share or snapshot, `{id, name | null, kind: "user"}`, or null.
  # #469: named only as members of the organization, checked now (Authors).
  defp with_creators(%{rows: rows} = page, org) do
    names = Authors.members(org, Enum.flat_map(rows, &[&1.created_by, Map.get(&1, :revoked_by)]))

    %{page | rows: Enum.map(rows, &actors(&1, names))}
  end

  # D20: a share row also says who revoked it.
  defp actors(row, names) do
    row = %{row | created_by: creator(row.created_by, names)}

    if Map.has_key?(row, :revoked_by),
      do: %{row | revoked_by: creator(row.revoked_by, names)},
      else: row
  end

  defp creator(id, members) when is_binary(id),
    do: members |> Authors.person(id) |> Map.put(:kind, "user")

  defp creator(_none, _names), do: nil

  defp deployment(deployment) do
    unless SettingsInput.text?(deployment.environment, 120, false),
      do: Repo.rollback(:unavailable)

    deployment
    |> Map.delete(:digest)
    |> Map.put(:digest_prefix, String.slice(deployment.digest, 0, 12))
    |> Map.put(:created_at, timestamp(deployment.created_at))
  end

  defp project_page(page, project), do: %{page | rows: Enum.map(page.rows, project)}
  defp timestamp(nil), do: nil
  defp timestamp(value), do: DateTime.to_iso8601(value)

  @doc """
  Runs a read projection against plain settings values (never a schema struct) while holding the
  dashboard's read lock, inside one transaction.
  """
  def with_settings_snapshot(org, mission, dashboard, callback) when is_function(callback, 1) do
    Repo.transaction(fn ->
      row =
        DashboardRow
        |> scoped(org, mission, dashboard)
        |> lock("FOR SHARE")
        |> Repo.one()

      case row do
        nil ->
          Repo.rollback(:unavailable)

        %DashboardRow{} = row ->
          row
          |> Map.take([
            :organization_id,
            :mission_id,
            :dashboard_id,
            :latest_version,
            :lock_version,
            :published_version,
            :lifecycle_state
          ])
          |> Map.put(:document, DashboardRow.to_document(row))
          |> callback.()
      end
    end)
  end

  defp shares(org, mission, dashboard, cursor) do
    scoped(DashboardShare, org, mission, dashboard)
    |> select([s], %{
      id: s.dashboard_share_id,
      data_visibility: s.data_visibility,
      expires_at: s.expires_at,
      revoked_at: s.revoked_at,
      revoked_by: s.revoked_by,
      created_at: s.inserted_at,
      created_by: s.created_by
    })
    |> page(:dashboard_share_id, cursor)
  end

  defp snapshots(org, mission, dashboard, cursor) do
    scoped(DashboardSnapshot, org, mission, dashboard)
    |> where([s], is_nil(s.deleted_at))
    |> select([s], %{
      id: s.dashboard_snapshot_id,
      document_version: s.dashboard_version,
      data_visibility: s.data_visibility,
      data_semantics: s.data_semantics,
      created_at: s.inserted_at,
      created_by: s.created_by,
      runtime_context: s.runtime_context
    })
    |> page(:dashboard_snapshot_id, cursor)
  end

  defp deployments(org, mission, dashboard, cursor) do
    scoped(DashboardDeployment, org, mission, dashboard)
    |> select([d], %{
      id: d.dashboard_deployment_id,
      document_version: d.dashboard_version,
      environment: fragment("left(?, 121)", d.environment),
      digest: d.artifact_digest,
      status: d.status,
      created_at: d.inserted_at
    })
    |> page(:dashboard_deployment_id, cursor)
  end

  defp scoped(schema, org, mission, dashboard),
    do:
      where(
        schema,
        [r],
        r.organization_id == ^org and r.mission_id == ^mission and r.dashboard_id == ^dashboard
      )

  defp page(query, key, cursor) do
    query = if cursor, do: where(query, [r], field(r, ^key) > ^cursor), else: query
    rows = query |> order_by([r], asc: field(r, ^key)) |> limit(26) |> Repo.all()
    visible = Enum.take(rows, 25)
    %{rows: visible, next: if(length(rows) > 25, do: List.last(visible).id, else: nil)}
  end
end
