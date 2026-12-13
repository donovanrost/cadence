defmodule Cadence.Management.MissionModels.CompositionProvenance do
  @moduledoc """
  The mission-model half of a composition's catalog provenance (D3, #544): which one-layer
  composition a revision's imported layer forms, which revisions carry a composition's layer, and
  a composition's display number. `Cadence.Management.Catalog.CompositionPins` adds the catalog
  revision side; the two features meet through ids, never through each other's rows.
  """

  import Ecto.Query

  alias Cadence.Management.MissionModels.{
    CompositionLayerRow,
    CompositionNumberRow,
    CompositionRow,
    Compositions,
    LayerRow,
    RevisionLayerRow
  }

  alias Cadence.Platform.Repo

  @doc """
  The one-layer composition (the layer at '/') that revision `revision_id`'s imported layer forms,
  when exactly one imported layer is carried and the composition is stored in the tenant.
  """
  @spec one_layer_composition(binary(), binary(), binary()) :: {:ok, binary()} | {:error, :none}
  def one_layer_composition(organization_id, mission_id, revision_id) do
    with [layer_id] <- imported_layers(organization_id, mission_id, revision_id),
         id = Compositions.id(organization_id, mission_id, [{layer_id, "/"}]),
         true <- stored?(organization_id, mission_id, id) do
      {:ok, id}
    else
      _none -> {:error, :none}
    end
  end

  @doc """
  The revisions that carry the layer of a one-layer composition, as `{:ok, [revision_id]}`; `:none`
  for a composition of several layers or of none (one statement for the layers and their carriers).
  """
  @spec carriers(binary(), binary(), binary()) :: {:ok, [binary()]} | :none
  def carriers(organization_id, mission_id, composition_id) do
    from(layer in CompositionLayerRow,
      left_join: carried in RevisionLayerRow,
      on: carried.layer_id == layer.layer_id,
      where:
        layer.organization_id == ^organization_id and layer.mission_id == ^mission_id and
          layer.composition_id == ^composition_id,
      select: {layer.layer_id, carried.revision_id}
    )
    |> Repo.all()
    |> case do
      [] ->
        :none

      pairs ->
        case pairs |> Enum.map(&elem(&1, 0)) |> Enum.uniq() do
          [_one] -> {:ok, for({_layer, revision} when is_binary(revision) <- pairs, do: revision)}
          _several -> :none
        end
    end
  end

  @doc "A composition's per-mission display number (D2, #543), or nil. Display only, never a key."
  @spec number(binary(), binary(), binary()) :: pos_integer() | nil
  def number(organization_id, mission_id, composition_id) do
    from(number in CompositionNumberRow,
      where:
        number.organization_id == ^organization_id and number.mission_id == ^mission_id and
          number.composition_id == ^composition_id,
      select: number.number
    )
    |> Repo.one()
  end

  defp imported_layers(organization_id, mission_id, revision_id) do
    from(carried in RevisionLayerRow,
      join: layer in LayerRow,
      on: layer.layer_id == carried.layer_id,
      where:
        carried.revision_id == ^revision_id and
          layer.organization_id == ^organization_id and layer.mission_id == ^mission_id and
          layer.layer_kind == "imported",
      select: layer.layer_id
    )
    |> Repo.all()
  end

  defp stored?(organization_id, mission_id, composition_id) do
    CompositionRow
    |> where(
      [row],
      row.organization_id == ^organization_id and row.mission_id == ^mission_id and
        row.composition_id == ^composition_id
    )
    |> Repo.exists?()
  end
end
