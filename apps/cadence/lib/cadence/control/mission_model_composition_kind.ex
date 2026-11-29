defmodule Cadence.Control.MissionModelCompositionKind do
  @moduledoc "Creation of immutable mission compositions through the configuration lane."

  @behaviour Cadence.Platform.ConfigKind

  alias Cadence.Catalog.MissionModel.Mount
  alias Cadence.Control.MissionModelCompositionChecks
  alias Cadence.MissionModels.Compositions

  @kind "mission_model_composition"

  @impl true
  def kind, do: @kind

  @impl true
  def id_prefix, do: @kind

  @impl true
  def create_entity_id(org, mission, document), do: Compositions.id(org, mission, refs(document))

  @impl true
  def load(org, mission, ids) do
    org
    |> Compositions.numbers(mission, ids)
    |> Map.new(fn {id, number} ->
      {id, %{"composition_id" => id, "number" => number}}
    end)
  end

  @impl true
  def normalize(:create, _id, %{"imported_layers" => entries} = document)
      when is_list(entries) and map_size(document) == 1 do
    max = Mount.max_layers()

    cond do
      entries == [] ->
        invalid(:composition_empty, "Choose at least one catalog.")

      length(entries) > max ->
        invalid(:composition_too_many_catalogs, "Choose at most #{max} catalogs.", %{max: max})

      true ->
        with :ok <- validate_entries(entries), do: {:ok, document}
    end
  end

  def normalize(:create, _id, _document),
    do: invalid(:composition_empty, "Choose at least one imported catalog and its mount.")

  def normalize(_action, _id, _document),
    do: {:error, [%{path: "document", message: "Compositions can only be created."}]}

  @impl true
  def validate(_org, _mission, :create, _id, %{} = previous, _document) do
    exists(previous["composition_id"], previous["number"])
  end

  def validate(org, mission, :create, _id, nil, document) do
    validate_imports(org, mission, refs(document))
  end

  @impl true
  def write(_org, _mission, :create, _id, nil, document, %{preview: true}) do
    # The compatibility checks compile the proposed base without writing any plans or links.
    {:ok, document, []}
  end

  def write(org, mission, :create, id, nil, document, %{author: author}) do
    with {:ok, _composition} <-
           Compositions.insert_or_get(org, mission, refs(document), actor(author),
             require_new: true
           ),
         {:ok, effective_revision_id} <- Compositions.effective_revision(org, mission, id, nil) do
      number = Map.fetch!(Compositions.numbers(org, mission, [id]), id)

      {:ok,
       Map.merge(document, %{
         "composition_id" => id,
         "number" => number,
         "effective_revision_id" => effective_revision_id
       }), []}
    else
      {:error, {:composition_exists, existing}} ->
        exists(existing, Map.fetch!(Compositions.numbers(org, mission, [existing]), existing))

      {:error, _reason} = error ->
        error
    end
  end

  @impl true
  def holds(org, mission, entries) do
    compositions = for %{kind: @kind} = entry <- entries, do: entry
    MissionModelCompositionChecks.check(org, mission, compositions)
  end

  @impl true
  def summary(:create, nil, document),
    do: "Compose #{length(document["imported_layers"])} catalog(s)"

  @impl true
  def runtime_impact(:create, nil, _document), do: :none

  @doc false
  def refs(document), do: Enum.map(document["imported_layers"], &{&1["layer_id"], &1["mount"]})

  defp validate_entries(entries) do
    entries
    |> Enum.with_index()
    |> Enum.reduce_while({MapSet.new(), false}, fn {entry, index}, seen ->
      case validate_entry(entry, index, seen) do
        {:ok, next} -> {:cont, next}
        {:error, _fields} = error -> {:halt, error}
      end
    end)
    |> case do
      {:error, _fields} = error -> error
      {_ids, _primary} -> :ok
    end
  end

  defp validate_entry(%{"layer_id" => id, "mount" => mount} = entry, index, {ids, primary})
       when is_binary(id) and map_size(entry) == 2 do
    cond do
      MapSet.member?(ids, id) ->
        invalid(:composition_layer_repeated, "Choose each catalog once.", %{index: index})

      primary and mount == "/" ->
        invalid(:primary_mount_taken, "Only one catalog can be at the top.", %{index: index})

      true ->
        with :ok <- validate_mount(mount, index),
             do: {:ok, {MapSet.put(ids, id), primary or mount == "/"}}
    end
  end

  defp validate_entry(_entry, index, _seen),
    do: invalid(:composition_layer_unknown, "Choose an imported catalog.", %{index: index})

  defp validate_mount(mount, index) do
    case Mount.validate_path(mount) do
      :ok ->
        :ok

      {:error, :invalid_path} ->
        invalid(:mount_invalid, "Enter a plain absolute mount.", %{index: index})

      {:error, :too_deep} ->
        invalid(:mount_too_deep, "The mount has too many segments.", %{
          index: index,
          max: Mount.max_depth()
        })
    end
  end

  defp validate_imports(org, mission, refs) do
    ids = Enum.map(refs, &elem(&1, 0))

    case Compositions.imported_layers(org, mission, ids) do
      {:ok, _layers} ->
        :ok

      {:error, {reason, id}} when reason in [:unknown_layer, :not_imported] ->
        index = Enum.find_index(ids, &(&1 == id))

        invalid(:composition_layer_unknown, "Choose an imported catalog of this mission.", %{
          index: index
        })
    end
  end

  defp invalid(code, message, details \\ %{}),
    do: {:error, [%{path: "document", code: code, message: message, details: details}]}

  defp exists(id, number),
    do:
      invalid(:composition_exists, "This composition already exists.", %{
        composition_id: id,
        number: number
      })

  defp actor(%{"kind" => "user", "id" => id}), do: %{"actor_kind" => "user", "user_id" => id}

  defp actor(%{"kind" => "service", "id" => id}),
    do: %{"actor_kind" => "service", "service_identity_id" => id}

  defp actor(%{"kind" => "system", "id" => id} = actor),
    do: %{"actor_kind" => "system", "system_id" => id, "run_by" => actor["run_by"]}

  defp actor(%{"actor_kind" => _kind} = actor), do: actor
end
