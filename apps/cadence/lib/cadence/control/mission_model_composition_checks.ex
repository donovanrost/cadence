defmodule Cadence.Control.MissionModelCompositionChecks do
  @moduledoc false

  alias Cadence.Catalog.MissionModel.Mount
  alias Cadence.Control.{MissionModelCompositionKind, MonitoringGeneration}
  alias Cadence.MissionModels.{CompositionRekeys, Compositions, CompositionViews}
  alias Cadence.SpacecraftStore.Overrides
  alias Cadence.SpacecraftTypeStore

  def check(_org, _mission, []), do: []

  def check(org, mission, entries) do
    entries = Enum.reject(entries, &Map.has_key?(&1.proposed, "effective_revision_id"))
    check_proposals(org, mission, entries)
  end

  defp check_proposals(_org, _mission, []), do: []

  defp check_proposals(org, mission, entries) do
    refs = Enum.map(entries, &MissionModelCompositionKind.refs(&1.proposed))
    ids = refs |> Enum.flat_map(&Enum.map(&1, fn {id, _mount} -> id end)) |> Enum.uniq()

    in_use =
      MonitoringGeneration.compositions_in_use(org, mission) ++
        SpacecraftTypeStore.composition_pins(org, mission) ++
        Overrides.text_values_at(org, mission, "composition_id")

    scope = %{
      org: org,
      mission: mission,
      in_use: Compositions.in_use_mounts(org, mission, in_use, ids)
    }

    Enum.flat_map(entries, &checks(scope, &1))
  end

  defp checks(scope, entry) do
    refs = MissionModelCompositionKind.refs(entry.proposed)
    mounts = Map.new(refs)

    with {:ok, layers} <-
           Compositions.imported_layers(scope.org, scope.mission, Enum.map(refs, &elem(&1, 0))),
         :ok <- Mount.check(layers, mounts),
         {:ok, diagnostics} <- Compositions.base_diagnostics(layers, mounts) do
      Enum.map(diagnostics, &compile_item(entry, &1.code, &1.layer, &1.message)) ++
        rekeys(scope.in_use, entry, layers, mounts)
    else
      {:error, {:mission_model_mount_collision, %{layer_ids: ids, mounts: paths}}} ->
        [collision(scope, entry, ids, paths)]

      {:error, _reason} ->
        [compile_item(entry, "MM_COMPOSITION_INVALID", nil, "The composition could not compile.")]
    end
  end

  defp rekeys(in_use, entry, layers, mounts) do
    by_id = Map.new(layers, &{&1.layer_id, &1})

    for %{layer: layer, from: from} = use <- in_use,
        to = Map.get(mounts, layer),
        not is_nil(to) and from != to do
      identities = CompositionRekeys.identities(Map.fetch!(by_id, layer), from, to)

      details =
        Map.merge(use, %{
          to: to,
          identities_count: length(identities),
          identities: Enum.take(identities, 10)
        })

      item(entry, :mm_rekey, details, "This mount changes names used by the mission.")
    end
  end

  defp collision(scope, entry, [first, second], [first_mount, second_mount]) do
    sources = CompositionViews.catalog_sources(scope.org, scope.mission, [first, second])

    {layer, mount, against} =
      case first_mount do
        "/" ->
          name = second_mount |> String.split("/", trim: true) |> hd()

          {second, second_mount,
           %{kind: :primary_name, name: name, layer_id: first, catalog_revision: sources[first]}}

        _path ->
          {first, first_mount,
           %{
             kind: :layer,
             layer_id: second,
             mount: second_mount,
             catalog_revision: sources[second]
           }}
      end

    entry
    |> item(
      :mm_mount_collision,
      %{layer: layer, mount: mount, against: against},
      "The catalog mounts overlap."
    )
    |> Map.put(:verdict, :no_go)
  end

  defp compile_item(entry, code, layer, sentence) do
    entry
    |> item(:mm_compile_no_go, %{code: code, layer: layer}, sentence)
    |> Map.put(:verdict, :no_go)
  end

  defp item(entry, reason, details, sentence) do
    %{
      kind: entry.kind,
      entity_id: entry.entity_id,
      op_id: nil,
      change_id: nil,
      reason: reason,
      details: details,
      sentence: sentence
    }
  end
end
