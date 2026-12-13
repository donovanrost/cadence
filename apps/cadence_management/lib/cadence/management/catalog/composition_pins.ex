defmodule Cadence.Management.Catalog.CompositionPins do
  @moduledoc """
  Between a catalog revision and the one-layer composition it imported (D3, #544): the
  provenance catalog revision of a composition pin, and the composition a catalog rollout pins.
  A composition of more than one layer (D4) has no catalog revision. In the catalog context
  because it reads catalog revision rows; the composition side comes from
  `Cadence.Management.MissionModels.CompositionProvenance`.
  """

  import Ecto.Query

  alias Cadence.Management.Catalog.RevisionRow, as: CatalogRevisionRow
  alias Cadence.Management.MissionModels.CompositionProvenance
  alias Cadence.Platform.Repo

  @doc "The catalog revision's one-layer composition at '/', when it exists in the tenant."
  @spec for_catalog_revision(binary(), binary(), binary()) :: {:ok, binary()} | {:error, :none}
  def for_catalog_revision(organization_id, mission_id, catalog_revision_id) do
    case model_revision(organization_id, mission_id, catalog_revision_id) do
      nil ->
        {:error, :none}

      revision_id ->
        CompositionProvenance.one_layer_composition(organization_id, mission_id, revision_id)
    end
  end

  @doc """
  The provenance catalog revision of a one-layer composition: the earliest catalog revision in the
  tenant that imported its layer (by `inserted_at`, then id; domain's rule on #543). Nil for a
  composition of several layers, or one no catalog revision imported.
  """
  @spec catalog_revision_for(binary(), binary(), binary()) :: binary() | nil
  def catalog_revision_for(organization_id, mission_id, composition_id) do
    case CompositionProvenance.carriers(organization_id, mission_id, composition_id) do
      {:ok, [_ | _] = revision_ids} ->
        from(catalog in CatalogRevisionRow,
          where:
            catalog.organization_id == ^organization_id and catalog.mission_id == ^mission_id and
              catalog.mission_model_revision_id in ^revision_ids,
          order_by: [asc: catalog.inserted_at, asc: catalog.catalog_revision_id],
          limit: 1,
          select: catalog.catalog_revision_id
        )
        |> Repo.one()

      _none ->
        nil
    end
  end

  @doc "A catalog revision's number in its database, or nil when it isn't the tenant's."
  @spec catalog_number(binary(), binary(), binary() | nil) :: integer() | nil
  def catalog_number(_organization_id, _mission_id, nil), do: nil

  def catalog_number(organization_id, mission_id, catalog_revision_id) do
    from(catalog in CatalogRevisionRow,
      where:
        catalog.catalog_revision_id == ^catalog_revision_id and
          catalog.organization_id == ^organization_id and catalog.mission_id == ^mission_id,
      select: catalog.revision_number
    )
    |> Repo.one()
  end

  defp model_revision(organization_id, mission_id, catalog_revision_id) do
    from(catalog in CatalogRevisionRow,
      where:
        catalog.catalog_revision_id == ^catalog_revision_id and
          catalog.organization_id == ^organization_id and catalog.mission_id == ^mission_id,
      select: catalog.mission_model_revision_id
    )
    |> Repo.one()
  end
end
