defmodule Cadence.Models.CatalogChoices do
  @moduledoc """
  Bounded catalog choices for spacecraft setup; list reads do not hydrate model documents. The
  statements read Models' own tables, so they live here and Fleet's setup view calls them (the
  cross-schema read rule, ADR-026 section 7).
  """

  import Ecto.Query

  alias Cadence.Models.Catalog.DatabaseRow
  alias Cadence.Models.Catalog.RevisionRow, as: CatalogRevisionRow
  alias Cadence.Models.MissionModels.RevisionRow, as: ModelRevisionRow
  alias Cadence.Models.MissionModels.RuntimePlanRow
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
end
