defmodule Cadence.Fleet.ModelPromotion.SpacecraftBindings do
  @moduledoc "Admits the exact model assigned to each spacecraft in an activation generation."

  alias Cadence.Fleet.Directory
  alias Cadence.Fleet.ModelPromotion
  alias Cadence.Fleet.Snapshot
  alias Cadence.Models.Catalog
  alias Cadence.Models.MissionModels

  def validate(organization_id, mission_id, metadata) do
    with {:ok, entries} <- Snapshot.entries(metadata),
         :ok <- validate_entries(organization_id, mission_id, entries) do
      validate_models(organization_id, mission_id, entries)
    end
  end

  # Each entry's spacecraft exists, its catalog is the model's (or a linked composition's), and its
  # source endpoints are its own. The spacecraft and endpoints are read once for the whole fleet and
  # each distinct catalog once, so an approval of a large review runs a number of queries that does
  # not grow per spacecraft (#1020); the checks and their order per entry are unchanged.
  defp validate_entries(organization_id, mission_id, entries) do
    ids = entries |> Map.keys() |> Enum.sort()

    with {:ok, spacecraft} <-
           Directory.spacecraft_by_ids(organization_id, mission_id, ids) do
      endpoints =
        Directory.source_endpoints_by_spacecraft(organization_id, mission_id, ids)

      context = %{spacecraft: spacecraft, endpoints: endpoints}
      each_entry(ids, entries, {organization_id, mission_id}, context)
    end
  end

  defp each_entry(ids, entries, scope, context) do
    Enum.reduce_while(ids, {:ok, %{}}, fn id, {:ok, memo} ->
      case validate_entry(scope, id, entries[id], context, memo) do
        {:ok, memo} -> {:cont, {:ok, memo}}
        {:error, _reason} = error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, _memo} -> :ok
      error -> error
    end
  end

  defp validate_models(organization_id, mission_id, entries) do
    entries
    |> Enum.map(fn {_id, entry} -> entry["mission_model"] end)
    |> Enum.uniq()
    |> Enum.reduce_while(:ok, fn manifest, :ok ->
      case ModelPromotion.runtime_basis(organization_id, mission_id, manifest) do
        {:ok, _} -> {:cont, :ok}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp validate_entry({organization_id, mission_id}, spacecraft_id, entry, context, memo) do
    catalog_id = entry["catalog_revision_id"]
    model_id = entry["mission_model"]["revision_id"]

    with :ok <- spacecraft_exists(context.spacecraft, spacecraft_id),
         {:ok, catalog, memo} <- catalog(organization_id, mission_id, catalog_id, memo),
         {:ok, true, memo} <- catalog_model(organization_id, mission_id, catalog, model_id, memo),
         :ok <- validate_endpoints(context.endpoints, spacecraft_id, entry) do
      {:ok, memo}
    else
      {:ok, false, _memo} -> {:error, :spacecraft_catalog_model_mismatch}
      {:error, reason} -> {:error, reason}
    end
  end

  defp spacecraft_exists(spacecraft, id),
    do: if(is_map_key(spacecraft, id), do: :ok, else: {:error, :spacecraft_not_found})

  defp catalog(organization_id, mission_id, catalog_id, memo) do
    case memo do
      %{{:catalog, ^catalog_id} => catalog} ->
        {:ok, catalog, memo}

      _ ->
        with {:ok, catalog} <- Catalog.fetch_revision(organization_id, mission_id, catalog_id),
             do: {:ok, catalog, Map.put(memo, {:catalog, catalog_id}, catalog)}
    end
  end

  # Each distinct (catalog, model revision) pair is decided once.
  defp catalog_model(organization_id, mission_id, catalog, model_id, memo) do
    key = {:model, catalog.catalog_revision_id, model_id}

    case memo do
      %{^key => answer} ->
        {:ok, answer, memo}

      _ ->
        answer = catalog_model?(organization_id, mission_id, catalog, model_id)
        {:ok, answer, Map.put(memo, key, answer)}
    end
  end

  # The catalog's own model revision, or (D3, #544) a revision its one-layer composition links:
  # after a compiler version bump the craft runs the selected approved compile, not the catalog's
  # newest. A revision of another composition is still a mismatch.
  defp catalog_model?(_organization_id, _mission_id, %{mission_model_revision_id: id}, id),
    do: true

  defp catalog_model?(organization_id, mission_id, catalog, revision_id)
       when is_binary(revision_id) do
    with {:ok, composition} <-
           Catalog.composition_of_catalog_revision(
             organization_id,
             mission_id,
             catalog.catalog_revision_id
           ),
         {:ok, %{composition_id: ^composition}} <-
           MissionModels.composition_of_revision(organization_id, mission_id, revision_id) do
      true
    else
      _other -> false
    end
  end

  defp catalog_model?(_organization_id, _mission_id, _catalog, _revision_id), do: false

  def runtime_basis(activation) do
    with {:ok, entries} <- Snapshot.entries(activation.metadata),
         {:ok, bases} <- resolve_entries(activation, entries) do
      # The complete source map is part of the receiver's runtime identity. A
      # partition must select its own entry before executing any model plan.
      [{_endpoint, first} | _] = Enum.sort(bases)
      {:ok, Map.put(first, :source_runtime_bases, bases)}
    end
  end

  def runtime_basis(activation, source_endpoint_id) do
    with {:ok, entry} <- Snapshot.entry_for_source(activation.metadata, source_endpoint_id) do
      ModelPromotion.runtime_basis(%{activation | metadata: entry})
    end
  end

  @doc """
  The runtime basis commands run against for many source endpoints at once, `%{source_id => {:ok,
  basis} | {:error, reason}}`; each answer is what `runtime_basis/2` gives for a commanding-enabled
  entry, and `{:error, :spacecraft_commanding_not_active}` for an endpoint with no entry or an entry
  with commanding off. The fleet entries are one read, and each distinct mission-model manifest is
  loaded once (a fleet of thousands runs a few revisions).
  """
  @spec command_runtime_bases(map(), [binary() | nil]) :: %{
          (binary() | nil) => {:ok, map()} | {:error, term()}
        }
  def command_runtime_bases(activation, source_ids) do
    ids = source_ids |> Enum.filter(&is_binary/1) |> Enum.uniq()

    case Snapshot.entries_for_sources(activation.metadata, ids) do
      {:ok, entries} ->
        loaded =
          entries
          |> Map.values()
          |> Enum.filter(& &1["commanding_enabled"])
          |> Enum.map(& &1["mission_model"])
          |> Enum.uniq()
          |> Map.new(
            &{&1,
             ModelPromotion.runtime_basis(%{activation | metadata: %{"mission_model" => &1}})}
          )

        Map.new(source_ids, fn id ->
          {id, command_runtime_base(Map.get(entries, id), loaded)}
        end)

      {:error, _reason} ->
        Map.new(source_ids, &{&1, {:error, :spacecraft_commanding_not_active}})
    end
  end

  defp command_runtime_base(%{"commanding_enabled" => true} = entry, loaded),
    do: Map.fetch!(loaded, entry["mission_model"])

  defp command_runtime_base(_entry, _loaded), do: {:error, :spacecraft_commanding_not_active}

  def command_basis(activation, source_endpoint_id) do
    with {:ok, entry} <- command_entry(activation.metadata, source_endpoint_id),
         true <- entry["commanding_enabled"] do
      MissionModels.command_authoring_basis(
        activation.organization_id,
        activation.mission_id,
        entry["mission_model"]
      )
    else
      false -> {:error, :spacecraft_commanding_not_active}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  `command_basis/2` for many source endpoints at once: `%{source_id => {:ok, basis} | {:error,
  reason}}`, with the same answer for each. The fleet entries are one read, and each distinct
  mission-model manifest is loaded once (a fleet of thousands runs a few revisions).
  """
  @spec command_bases(map(), [binary()]) :: %{binary() => {:ok, map()} | {:error, term()}}
  def command_bases(activation, source_ids) do
    case Snapshot.entries_for_sources(activation.metadata, source_ids) do
      {:ok, entries} ->
        loaded =
          entries
          |> Map.values()
          |> Enum.filter(& &1["commanding_enabled"])
          |> Enum.map(& &1["mission_model"])
          |> Enum.uniq()
          |> Map.new(
            &{&1,
             MissionModels.command_authoring_basis(
               activation.organization_id,
               activation.mission_id,
               &1
             )}
          )

        Map.new(source_ids, fn id ->
          {id, command_base(Map.get(entries, id), loaded)}
        end)

      {:error, reason} ->
        Map.new(source_ids, &{&1, {:error, reason}})
    end
  end

  defp command_base(nil, _loaded), do: {:error, :spacecraft_model_not_active}

  defp command_base(%{"commanding_enabled" => true, "mission_model" => manifest}, loaded),
    do: Map.fetch!(loaded, manifest)

  defp command_base(_entry, _loaded), do: {:error, :spacecraft_commanding_not_active}

  defp command_entry(metadata, nil), do: Snapshot.first_commanding_entry(metadata)

  defp command_entry(metadata, source), do: Snapshot.entry_for_source(metadata, source)

  defp resolve_entries(activation, entries) do
    entries
    |> Enum.group_by(fn {_id, entry} -> {entry["mission_model"], profile_framing(entry)} end)
    |> Enum.reduce_while({:ok, %{}}, fn {{manifest, framing}, grouped}, {:ok, bases} ->
      case ModelPromotion.runtime_basis(%{
             activation
             | metadata: %{"mission_model" => manifest}
           }) do
        {:ok, basis} ->
          {:cont, {:ok, Map.merge(bases, source_bases(grouped, basis, framing))}}

        {:error, reason} ->
          {:halt, {:error, reason}}
      end
    end)
  end

  defp source_bases(grouped, basis, framing) do
    basis = if framing, do: Map.put(basis, :framing, framing), else: basis

    grouped
    |> Enum.flat_map(&Map.fetch!(elem(&1, 1), "source_endpoint_ids"))
    |> Map.new(&{&1, basis})
  end

  # Only entries produced with profile framing authority (change-set generations) carry framing
  # into the runtime; legacy entries keep decoding with the transport's ingress metadata.
  defp profile_framing(%{"framing_authority" => "profile", "framing" => %{} = framing}),
    do: framing

  defp profile_framing(_entry), do: nil

  defp validate_endpoints(endpoints, spacecraft_id, entry) do
    own = endpoints |> Map.get(spacecraft_id, []) |> MapSet.new(& &1.id)

    if Enum.all?(entry["source_endpoint_ids"], &MapSet.member?(own, &1)),
      do: :ok,
      else: {:error, :spacecraft_model_source_mismatch}
  end
end
