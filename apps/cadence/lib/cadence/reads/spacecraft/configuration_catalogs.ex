defmodule Cadence.Reads.Spacecraft.ConfigurationCatalogs do
  @moduledoc "Bounded catalog choices for spacecraft setup; list reads do not hydrate model documents."

  import Ecto.Query

  alias Cadence.Management.Applications.SpacecraftConfiguration.Drafts, as: ConfigurationDrafts
  alias Cadence.Management.Applications.TelemetryDecom
  alias Cadence.Management.Catalog.DatabaseRow
  alias Cadence.Management.Catalog.RevisionRow, as: CatalogRevisionRow
  alias Cadence.Management.MissionModels.RevisionRow, as: ModelRevisionRow
  alias Cadence.Management.MissionModels.RuntimePlanRow
  alias Cadence.Platform.Repo

  @doc "Bounded catalog summaries for the setup form, the selected ones first."
  def list(mission, selected_ids \\ []) do
    selected_ids = Enum.reject(selected_ids, &is_nil/1) |> Enum.uniq()

    from(revision in CatalogRevisionRow,
      join: database in DatabaseRow,
      on: database.catalog_database_id == revision.catalog_database_id,
      join: model in ModelRevisionRow,
      on: model.revision_id == revision.mission_model_revision_id,
      where:
        revision.organization_id == ^mission.organization_id and
          revision.mission_id == ^mission.mission_id,
      order_by: [
        desc: revision.catalog_revision_id in ^selected_ids,
        desc: revision.inserted_at,
        asc: revision.catalog_revision_id
      ],
      limit: 100,
      select: %{
        id: revision.catalog_revision_id,
        name: database.name,
        label: revision.revision_label,
        number: revision.revision_number,
        model_id: model.revision_id,
        # #595b (fe-setup): the model gate's state, candidate | approved | rejected | retired.
        approval_status: model.status,
        declarations: model.declaration_count
      }
    )
    |> Repo.all()
    |> Enum.map(fn revision ->
      counts = counts(mission, revision.model_id)

      revision
      |> Map.drop([:model_id])
      |> Map.merge(counts)
      |> Map.put(:href, "/missions/#{mission.mission_id}/catalog/revisions/#{revision.id}")
    end)
  end

  defp counts(mission, revision_id) do
    rows =
      from(plan in RuntimePlanRow,
        where:
          plan.organization_id == ^mission.organization_id and
            plan.mission_id == ^mission.mission_id and plan.revision_id == ^revision_id and
            plan.target in ["telemetry", "command"],
        select:
          {plan.target,
           fragment(
             "COALESCE(jsonb_array_length(? #> '{value,plan,packet_definitions}'), 0)",
             plan.plan_document
           ),
           fragment(
             "COALESCE(jsonb_array_length(? #> '{value,plan,runtime_definitions}'), 0)",
             plan.plan_document
           )}
      )
      |> Repo.all()

    %{
      packets: Enum.reduce(rows, 0, fn {_, packets, _}, total -> total + packets end),
      commands: Enum.reduce(rows, 0, fn {_, _, commands}, total -> total + commands end)
    }
  end

  def packets(scope, mission_id, spacecraft_id, catalog_id) do
    with {:ok, _mission, _craft} <-
           ConfigurationDrafts.authorize(scope, mission_id, spacecraft_id),
         true <- is_binary(catalog_id) and byte_size(catalog_id) in 1..255,
         {:ok, %{rows: rows}} <-
           TelemetryDecom.list_revision_apid_rows(
             scope.organization_id,
             mission_id,
             catalog_id
           ) do
      {:ok,
       %{
         catalog_id: catalog_id,
         packets:
           Enum.take(rows, 2048)
           |> Enum.map(fn row ->
             %{
               apid: row.apid,
               name: Enum.map_join(row.packets, ", ", & &1.packet_name),
               definitions: row.def_count
             }
           end)
       }}
    else
      false -> {:error, :spacecraft_catalog_unavailable}
      {:error, reason} -> {:error, reason}
    end
  end
end
