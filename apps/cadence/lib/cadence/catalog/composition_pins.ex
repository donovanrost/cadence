defmodule Cadence.Catalog.CompositionPins do
  @moduledoc """
  Between a catalog revision and the one-layer composition it imported (D3, #544): the
  provenance catalog revision of a composition pin, and the composition a catalog rollout pins.
  A composition of more than one layer (D4) has no catalog revision. In the catalog context
  because it reads catalog revision rows.
  """

  import Ecto.Query

  alias Cadence.Catalog.RevisionRow, as: CatalogRevisionRow

  alias Cadence.MissionModels.{
    CompositionLayerRow,
    CompositionNumberRow,
    CompositionRow,
    Compositions,
    LayerRow
  }

  alias Cadence.MissionModels.RevisionLayerRow
  alias Cadence.Repo

  @doc "The catalog revision's one-layer composition at '/', when it exists in the tenant."
  @spec for_catalog_revision(binary(), binary(), binary()) :: {:ok, binary()} | {:error, :none}
  def for_catalog_revision(organization_id, mission_id, catalog_revision_id) do
    case for_catalog_revisions(organization_id, mission_id, [catalog_revision_id]) do
      %{^catalog_revision_id => id} -> {:ok, id}
      _missing -> {:error, :none}
    end
  end

  @doc "The stored one-layer compositions for the requested catalog revisions, in two reads."
  def for_catalog_revisions(_organization_id, _mission_id, []), do: %{}

  def for_catalog_revisions(organization_id, mission_id, catalog_revision_ids) do
    candidates =
      organization_id
      |> layers(mission_id, catalog_revision_ids)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.flat_map(fn
        {catalog, [layer]} ->
          [{catalog, Compositions.id(organization_id, mission_id, [{layer, "/"}])}]

        _not_one ->
          []
      end)

    ids = Enum.map(candidates, &elem(&1, 1))

    stored =
      from(row in CompositionRow,
        where:
          row.organization_id == ^organization_id and row.mission_id == ^mission_id and
            row.composition_id in ^ids,
        select: row.composition_id
      )
      |> Repo.all()
      |> MapSet.new()

    for {catalog, id} <- candidates, MapSet.member?(stored, id), into: %{}, do: {catalog, id}
  end

  @doc """
  The provenance catalog revision of a one-layer composition: the earliest catalog revision in the
  tenant that imported its layer (by `inserted_at`, then id; domain's rule on #543). Nil for a
  composition of several layers, or one no catalog revision imported.
  """
  @spec catalog_revision_for(binary(), binary(), binary()) :: binary() | nil
  def catalog_revision_for(organization_id, mission_id, composition_id) do
    case composition_layers(organization_id, mission_id, composition_id) do
      [layer_id] ->
        from(catalog in CatalogRevisionRow,
          join: carried in RevisionLayerRow,
          on: carried.revision_id == catalog.mission_model_revision_id,
          where:
            catalog.organization_id == ^organization_id and catalog.mission_id == ^mission_id and
              carried.layer_id == ^layer_id,
          order_by: [asc: catalog.inserted_at, asc: catalog.catalog_revision_id],
          limit: 1,
          select: catalog.catalog_revision_id
        )
        |> Repo.one()

      _not_one ->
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

  @doc "A composition's per-mission display number (D2, #543), or nil. Display only, never a key."
  @spec composition_number(binary(), binary(), binary()) :: pos_integer() | nil
  def composition_number(organization_id, mission_id, composition_id) do
    from(number in CompositionNumberRow,
      where:
        number.organization_id == ^organization_id and number.mission_id == ^mission_id and
          number.composition_id == ^composition_id,
      select: number.number
    )
    |> Repo.one()
  end

  defp layers(organization_id, mission_id, catalog_revision_ids) do
    from(catalog in CatalogRevisionRow,
      join: carried in RevisionLayerRow,
      on: carried.revision_id == catalog.mission_model_revision_id,
      join: layer in LayerRow,
      on: layer.layer_id == carried.layer_id,
      where:
        catalog.catalog_revision_id in ^catalog_revision_ids and
          catalog.organization_id == ^organization_id and catalog.mission_id == ^mission_id and
          layer.organization_id == ^organization_id and layer.mission_id == ^mission_id and
          layer.layer_kind == "imported",
      select: {catalog.catalog_revision_id, layer.layer_id}
    )
    |> Repo.all()
  end

  defp composition_layers(organization_id, mission_id, composition_id) do
    from(layer in CompositionLayerRow,
      where:
        layer.organization_id == ^organization_id and layer.mission_id == ^mission_id and
          layer.composition_id == ^composition_id,
      select: layer.layer_id
    )
    |> Repo.all()
  end
end
