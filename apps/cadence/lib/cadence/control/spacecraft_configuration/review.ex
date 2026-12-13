defmodule Cadence.Control.SpacecraftConfiguration.Review do
  @moduledoc "Builds a reviewed spacecraft change while retaining every other spacecraft's active inputs."

  alias Cadence.Capability.Dispatch.BindingSet
  alias Cadence.Control.SpacecraftConfiguration.Active, as: ConfigurationActive
  alias Cadence.Management.Activations
  alias Cadence.Management.Applications.ConfigurationLock
  alias Cadence.Management.Applications.SpacecraftConfiguration.ApplicationInputs
  alias Cadence.Management.Applications.SpacecraftConfiguration.CatalogAuthority
  alias Cadence.Management.Applications.SpacecraftConfiguration.Drafts, as: ConfigurationDrafts
  alias Cadence.Management.Applications.TelemetryDecom
  alias Cadence.Management.Applications.TelemetryDecom.Config
  alias Cadence.Management.Catalog
  alias Cadence.Management.Catalog.ConfigurationReviews
  alias Cadence.Management.Catalog.FleetSnapshot
  alias Cadence.Management.Governance
  alias Cadence.Management.MissionModels
  alias Cadence.Management.MissionModels.TelemetryProjection
  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Platform.ScopedReadUpdates

  def request(scope, mission_id, spacecraft_id, expected_token, opts \\ []) do
    request_many(scope, mission_id, %{spacecraft_id => expected_token}, opts)
  end

  @doc """
  Reviews an exact set of spacecraft drafts (`spacecraft_id => token`) as one governed activation.
  There is no cap on the set: the evidence is stored by hash, not in the activation's metadata.
  """
  def request_many(scope, mission_id, tokens, opts \\ [])

  def request_many(scope, mission_id, tokens, opts)
      when is_map(tokens) and map_size(tokens) > 0 do
    {spacecraft_id, _token} = tokens |> Enum.sort() |> hd()

    with {:ok, mission, _spacecraft} <-
           ConfigurationDrafts.authorize(scope, mission_id, spacecraft_id) do
      ConfigurationLock.run(
        scope.organization_id,
        mission_id,
        fn ->
          request_locked(scope, mission, tokens, opts)
        end,
        timeout: 120_000
      )
      |> ScopedReadUpdates.publish_result(
        :spacecraft_configuration_changed,
        scope.organization_id,
        mission_id
      )
      |> ScopedReadUpdates.publish_result(:activations_changed, scope.organization_id, mission_id)
    end
  end

  def request_many(_, _, _, _), do: {:error, :spacecraft_configuration_review_unavailable}

  @doc """
  The tokens (`spacecraft_id => token`) of every spacecraft whose latest saved draft differs from
  its active configuration: what "review everything that's saved" covers. `{:error,
  :nothing_to_review}` when there is none.

  Resolved without the configuration lock: `request_many/4` checks every token exactly under it,
  so a draft saved in between is refused as changed, never reviewed in a different state.
  """
  @spec saved_tokens(map(), binary()) :: {:ok, %{binary() => binary()}} | {:error, term()}
  def saved_tokens(scope, mission_id) do
    with {:ok, mission} <- ConfigurationDrafts.authorize_mission(scope, mission_id),
         {:ok, active} <- ConfigurationActive.load(mission),
         [_ | _] = changed <- changed_since_active(mission, active),
         {:ok, craft} <-
           SpacecraftStore.fetch_spacecrafts_in_batches(
             mission.organization_id,
             mission_id,
             Enum.map(changed, & &1.spacecraft_id)
           ) do
      tokens =
        ConfigurationDrafts.tokens(
          mission,
          for(row <- changed, spacecraft = craft[row.spacecraft_id], do: {spacecraft, row})
        )

      if map_size(tokens) > 0, do: {:ok, tokens}, else: {:error, :nothing_to_review}
    else
      [] -> {:error, :nothing_to_review}
      {:error, reason} -> {:error, reason}
    end
  end

  defp changed_since_active(mission, active) do
    mission.organization_id
    |> ConfigurationDrafts.latest_for_mission(mission.mission_id)
    |> Enum.reject(fn row ->
      get_in(active.entries, [row.spacecraft_id, "configuration_revision_id"]) ==
        row.configuration_revision_id
    end)
  end

  defp request_locked(scope, mission, tokens, opts) do
    mission_id = mission.mission_id

    with {:ok, active} <- ConfigurationActive.load(mission),
         {:ok, prepared} <- prepare_drafts(mission, tokens),
         binding_set <- replace_contributions(mission, active, prepared),
         {:ok, _} <- Governance.persist_binding_set(scope.organization_id, binding_set),
         entries <- Map.merge(active.entries, Map.new(prepared, &{&1.id, &1.entry})),
         {:ok, fleet} <- FleetSnapshot.store(mission_id, entries),
         {:ok, review} <-
           ConfigurationReviews.store(
             mission.organization_id,
             mission_id,
             Enum.map(prepared, & &1.review)
           ),
         metadata <- FleetSnapshot.metadata(fleet, review_evidence(review, active)) do
      Activations.request(
        scope,
        mission_id,
        binding_set.binding_set_id,
        binding_set.version,
        Keyword.merge(opts, change_class: :mission_data_plane, metadata: metadata)
      )
    end
  end

  defp prepare_drafts(mission, tokens) do
    ids = for id <- Map.keys(tokens), is_binary(id) and id != "", do: id
    org = mission.organization_id
    mid = mission.mission_id
    {:ok, spacecraft} = SpacecraftStore.fetch_spacecrafts_in_batches(org, mid, ids)
    ids = Map.keys(spacecraft)

    context = %{
      mission: mission,
      spacecraft: spacecraft,
      saved: ConfigurationDrafts.latest_many(org, mid, ids),
      bases: ApplicationInputs.bases(mission, ids),
      catalogs: CatalogAuthority.effective_many(mission, spacecraft),
      endpoints: SourceEndpoints.list_source_endpoints_for_spacecrafts(org, mid, ids)
    }

    tokens
    |> Enum.sort()
    |> Enum.reduce_while({:ok, [], %{}}, fn {id, token}, {:ok, prepared, cache} ->
      case prepare_draft(context, id, token, cache) do
        {:ok, item, cache} -> {:cont, {:ok, [item | prepared], cache}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, prepared, _cache} -> {:ok, prepared}
      {:error, reason} -> {:error, reason}
    end
  end

  defp prepare_draft(_context, id, _token, _cache) when not is_binary(id),
    do: {:error, :invalid_spacecraft_scope}

  defp prepare_draft(context, id, expected_token, cache) do
    mission = context.mission
    row = context.saved[id]
    basis = context.bases[id]

    with {:ok, spacecraft} <- Map.fetch(context.spacecraft, id),
         token = ConfigurationDrafts.token(mission, spacecraft, row, basis),
         :ok <- ConfigurationDrafts.exact_token(token, expected_token),
         true <- not is_nil(row) and row.application_basis == basis,
         :ok <- ready(row.document),
         :ok <- CatalogAuthority.check_effective(context.catalogs[id], row.catalog_revision_id),
         :ok <- CatalogAuthority.switches_check(spacecraft, row.document),
         {:ok, inputs, cache} <-
           cached_inputs(cache, mission, row.catalog_revision_id, row.effective_revision_id),
         sources = Enum.map(Map.get(context.endpoints, id, []), & &1.source_endpoint_id),
         {:ok, item} <- compile(mission, id, row, inputs, sources) do
      review = %{
        id: id,
        configuration_revision_id: row.configuration_revision_id,
        configuration_token: token
      }

      {:ok, Map.put(item, :review, review), cache}
    else
      :error -> {:error, :spacecraft_not_found}
      false -> {:error, :spacecraft_configuration_review_unavailable}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Computes one assignment's activation contribution from preloaded source IDs and inputs
  shared by spacecraft on the same catalog and model revision.
  """
  @spec compile(map(), binary(), struct(), map(), [binary()]) :: {:ok, map()} | {:error, term()}
  def compile(mission, spacecraft_id, row, %{model: model, telemetry: telemetry}, sources) do
    with true <- length(sources) <= 100 || {:error, :spacecraft_source_limit_exceeded},
         true <- sources != [] || {:error, :spacecraft_configuration_review_unavailable},
         {:ok, contribution} <- contribution(mission, spacecraft_id, row, telemetry) do
      {:ok,
       %{
         id: spacecraft_id,
         contribution: contribution,
         entry: entry(row, sources, contribution, model)
       }}
    end
  end

  @doc "The next binding set: the active one with these spacecraft's contributions replaced."
  @spec binding_set(map(), map(), [map()]) :: struct()
  def binding_set(mission, active, items), do: replace_contributions(mission, active, items)

  defp review_evidence(review, active),
    do:
      ConfigurationReviews.metadata(review, active.activation && active.activation.activation_id)

  def ready(%{"catalog_revision_id" => nil}), do: {:error, :spacecraft_catalog_required}

  def ready(%{"telemetry_enabled" => true, "handled_apids" => []}),
    do: {:error, :spacecraft_packet_inputs_required}

  def ready(_document), do: :ok

  defp contribution(mission, spacecraft_id, row, telemetry) do
    document = row.document

    configs =
      if document["telemetry_enabled"] do
        [
          Config.new(%{
            organization_id: mission.organization_id,
            mission_id: mission.mission_id,
            spacecraft_id: spacecraft_id,
            configuration_version: row.version,
            catalog_revision_id: row.catalog_revision_id,
            handled_apids: document["handled_apids"],
            # #1191: routed downlink lands on the craft's managed endpoint, so that's what binds.
            source_endpoint_id: SourceEndpoints.managed_source_endpoint_id(spacecraft_id)
          })
        ]
      else
        []
      end

    TelemetryDecom.compile_mission_contribution(
      mission.organization_id,
      mission.mission_id,
      configs,
      telemetry: telemetry
    )
  end

  defp replace_contributions(mission, active, prepared) do
    replaced =
      prepared
      |> Enum.flat_map(fn item ->
        active.entries |> Map.get(item.id, %{}) |> Map.get("telemetry_capability_ids", [])
      end)
      |> MapSet.new()

    existing_instances =
      if active.binding_set, do: active.binding_set.capability_instances, else: []

    existing_rules = if active.binding_set, do: active.binding_set.rules, else: []
    id = TelemetryDecom.binding_set_id(mission.mission_id)

    version =
      case Governance.fetch_latest_binding_set(mission.organization_id, mission.mission_id, id) do
        {:ok, existing} -> existing.version + 1
        {:error, :binding_set_not_found} -> 1
      end

    BindingSet.new(%{
      organization_id: mission.organization_id,
      mission_id: mission.mission_id,
      binding_set_id: id,
      version: version,
      capability_instances:
        Enum.reject(existing_instances, &MapSet.member?(replaced, &1.capability_instance_id)) ++
          Enum.flat_map(prepared, & &1.contribution.capability_instances),
      rules:
        Enum.reject(existing_rules, &MapSet.member?(replaced, &1.capability_instance_id)) ++
          Enum.flat_map(prepared, & &1.contribution.rules)
    })
  end

  defp entry(row, sources, contribution, model) do
    %{
      "configuration_revision_id" => row.configuration_revision_id,
      "configuration_version" => row.version,
      "catalog_revision_id" => row.catalog_revision_id,
      "composition_id" => row.composition_id,
      "commanding_enabled" => row.document["commanding_enabled"],
      "document" => row.document,
      "mission_model" => model,
      "source_endpoint_ids" => sources,
      "telemetry_capability_ids" =>
        Enum.map(contribution.capability_instances, & &1.capability_instance_id)
    }
  end

  # #534: the telemetry's packet definition versions are resolved by content, with `acc` carrying
  # the generation's resolutions across its catalogs (amendment 1).
  # D3 (#544): `revision_id` is the revision the catalog's composition selected; nil keeps the
  # catalog's own (a catalog with no composition, as before).
  defp catalog_inputs(mission, catalog_id, acc, revision_id) do
    with {:ok, catalog} <-
           Catalog.fetch_revision(mission.organization_id, mission.mission_id, catalog_id),
         :ok <- has_mission_model(catalog),
         {:ok, model} <-
           MissionModels.fetch_revision(
             mission.organization_id,
             mission.mission_id,
             revision_id || catalog.mission_model_revision_id
           ),
         {:ok, plans} <-
           MissionModels.fetch_runtime_plans(
             mission.organization_id,
             mission.mission_id,
             model.revision_id
           ),
         {:ok, telemetry} <- TelemetryProjection.build(catalog, model, plans),
         {:ok, telemetry, acc} <-
           TelemetryProjection.resolve_versions(
             telemetry,
             mission.organization_id,
             mission.mission_id,
             acc
           ) do
      {:ok, %{model: MissionModels.manifest(model, plans), telemetry: telemetry}, acc}
    end
  end

  # The refusal the decom path gave before (api-ops): fetch_revision would raise on a nil id.
  defp has_mission_model(%{mission_model_revision_id: id}) when is_binary(id) and id != "",
    do: :ok

  defp has_mission_model(_catalog), do: {:error, :catalog_revision_missing_mission_model}

  # The generation's packet definition versions (#534, amendment 1), beside the per-catalog inputs.
  @versions {__MODULE__, :packet_definition_versions}

  @doc """
  Inputs for `catalog_id` from `cache`, loading them on the first use: `{:ok, inputs, cache}`. The
  cache also carries the generation's resolved packet definition versions, so its catalogs give
  distinct contents distinct versions (#534).
  """
  @spec cached_inputs(map(), map(), binary(), binary() | nil) ::
          {:ok, map(), map()} | {:error, term()}
  def cached_inputs(cache, mission, catalog_id, revision_id) do
    key = {catalog_id, revision_id}

    case Map.fetch(cache, key) do
      {:ok, inputs} ->
        {:ok, inputs, cache}

      :error ->
        acc = Map.get(cache, @versions, %{})

        with {:ok, inputs, acc} <- catalog_inputs(mission, catalog_id, acc, revision_id),
             do: {:ok, inputs, cache |> Map.put(key, inputs) |> Map.put(@versions, acc)}
    end
  end
end
