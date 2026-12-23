defmodule Cadence.Fleet.SpacecraftConfiguration.Active do
  @moduledoc "Reads immutable active spacecraft configurations, including the previous mission-wide basis."

  alias Cadence.Fleet.ActivationGenerations
  alias Cadence.Fleet.Governance
  alias Cadence.Fleet.Snapshot
  alias Cadence.Fleet.SourceEndpoints
  alias Cadence.Fleet.Spacecraft
  alias Cadence.Fleet.Spacecraft.Contracts.ConfigurationInput, as: ConfigurationInput
  alias Cadence.Models.Catalog

  @doc """
  The active generation: its activation and the spacecraft configuration entries it admitted.
  The binding set is not read here (QA-1901): a read of the entries needs none, and hydrating
  it expands and hashes every rule of the mission. A caller that builds the next set asks for
  it with `binding_set/2`.
  """
  def load(mission), do: with_activation(mission, &entries(mission, &1))

  @doc """
  `load/1` for the spacecraft a read is about: the same `%{activation, entries}` with the entries
  of `spacecraft_ids` only (one statement for a fleet of any size; a spacecraft that is not in the
  fleet has no entry). The per-spacecraft reads use this, never `load/1` (QA-2101); `load/1` is
  for the callers that build or admit the whole next generation.
  """
  @spec load_for(map(), [String.t()]) :: {:ok, map()} | {:error, term()}
  def load_for(mission, spacecraft_ids) when is_list(spacecraft_ids),
    do: with_activation(mission, &entries_for(mission, &1, spacecraft_ids))

  defp with_activation(mission, entries_of) do
    case ActivationGenerations.fetch_active_activation(
           mission.organization_id,
           mission.mission_id
         ) do
      {:ok, activation} ->
        with {:ok, entries} <- entries_of.(activation) do
          {:ok, %{activation: activation, entries: entries}}
        end

      {:error, :no_active_binding_set} ->
        {:ok, %{activation: nil, entries: %{}}}
    end
  end

  @doc """
  The activation's binding set, read in full and held to its stored hash
  (`Governance.fetch_binding_set/4`): for the callers that build the next set from it. `nil` when
  there is no activation.
  """
  @spec binding_set(map(), map() | nil) :: {:ok, struct() | nil} | {:error, term()}
  def binding_set(_mission, nil), do: {:ok, nil}

  def binding_set(mission, activation) do
    Governance.fetch_binding_set(
      mission.organization_id,
      mission.mission_id,
      activation.binding_set_id,
      activation.binding_set_version
    )
  end

  def source_ids(mission, spacecraft_id) do
    page =
      SourceEndpoints.list_source_endpoints_page(mission.organization_id, mission.mission_id,
        spacecraft_id: spacecraft_id,
        page_size: 100
      )

    if page.total_count <= 100,
      do: {:ok, Enum.map(page.items, & &1.source_endpoint_id) |> Enum.sort()},
      else: {:error, :spacecraft_source_limit_exceeded}
  end

  defp entries_for(_mission, _activation, []), do: {:ok, %{}}

  defp entries_for(_mission, %{metadata: metadata}, ids) when is_map_key(metadata, "fleet"),
    do: Snapshot.entries_for(metadata, ids)

  defp entries_for(_mission, %{metadata: metadata}, _ids)
       when not is_map_key(metadata, "mission_model"),
       do: {:ok, %{}}

  # The legacy basis (no fleet snapshot) is read off the binding set, for these craft only.
  defp entries_for(mission, activation, ids) do
    with {:ok, found} <-
           Spacecraft.fetch_spacecrafts(mission.organization_id, mission.mission_id, ids) do
      legacy_basis(mission, activation, found |> Map.values() |> Enum.sort_by(& &1.spacecraft_id))
    end
  end

  defp entries(_mission, %{metadata: metadata})
       when is_map_key(metadata, "fleet"),
       do: Snapshot.entries(metadata)

  defp entries(_mission, %{metadata: metadata})
       when not is_map_key(metadata, "mission_model"),
       do: {:ok, %{}}

  # The legacy basis (no fleet snapshot): the entries of the whole fleet (up to 100 spacecraft).
  defp entries(mission, activation) do
    fleet =
      Spacecraft.list_spacecraft_page(mission.organization_id, mission.mission_id, page_size: 100)

    if fleet.total_count > 100,
      do: {:error, :active_model_catalog_unavailable},
      else: legacy_basis(mission, activation, fleet.items)
  end

  defp legacy_basis(mission, activation, spacecraft) do
    model = activation.metadata["mission_model"]

    catalog =
      Enum.find(
        Catalog.list_revisions(mission.organization_id, mission.mission_id),
        &(&1.mission_model_revision_id == model["revision_id"])
      )

    with false <- is_nil(catalog),
         {:ok, binding_set} <- binding_set(mission, activation) do
      legacy_entries(spacecraft, mission, catalog, model, binding_set)
    else
      true -> {:error, :active_model_catalog_unavailable}
      {:error, reason} -> {:error, reason}
    end
  end

  defp legacy_entries(items, mission, catalog, model, binding_set) do
    Enum.reduce_while(items, {:ok, %{}}, fn spacecraft, {:ok, entries} ->
      case legacy_entry(mission, spacecraft, catalog, model, binding_set) do
        {:ok, nil} -> {:cont, {:ok, entries}}
        {:ok, entry} -> {:cont, {:ok, Map.put(entries, spacecraft.spacecraft_id, entry)}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
  end

  defp legacy_entry(mission, spacecraft, catalog, model, binding_set) do
    with {:ok, ids} <- source_ids(mission, spacecraft.spacecraft_id),
         {:ok, profile} <- Spacecraft.fetch_pinned_profile(mission, spacecraft) do
      # This namespace is produced by TelemetryDecom.compile_mission_contribution.
      # Preserve other applications' dispatch instances during the transition.
      telemetry =
        Enum.filter(binding_set.capability_instances, fn instance ->
          instance.source_endpoint_ref in ids and
            String.starts_with?(instance.capability_instance_id, "mission_model_telemetry:")
        end)

      document =
        Map.merge(ConfigurationInput.empty(), %{
          "catalog_revision_id" => catalog.catalog_revision_id,
          "commanding_enabled" => true,
          "telemetry_enabled" => telemetry != [],
          "handled_apids" =>
            Enum.map(telemetry, & &1.runtime_configuration.apid) |> Enum.uniq() |> Enum.sort(),
          "protocol" => ConfigurationInput.from_profile(profile)
        })

      entry = %{
        "configuration_revision_id" => nil,
        "configuration_version" => 0,
        "catalog_revision_id" => catalog.catalog_revision_id,
        "commanding_enabled" => true,
        "document" => document,
        "source_endpoint_ids" => ids,
        "mission_model" => model,
        "telemetry_capability_ids" => Enum.map(telemetry, & &1.capability_instance_id)
      }

      {:ok, if(ids == [], do: nil, else: entry)}
    end
  end
end
