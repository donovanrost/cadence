defmodule Cadence.Reads.Applications.TelemetryDecomConfigs do
  @moduledoc "Projects desired decom configuration and applied evidence without copying either."

  alias Cadence.Management.SourceEndpoints
  alias Cadence.Management.SpacecraftAssignments
  alias Cadence.Management.TelemetryDecom.Contracts.TelemetryDecomConfig
  alias Cadence.Reads.MissionModels.ActiveBasis

  @doc "The configuration of one spacecraft, or `{:error, :not_configured}`."
  @spec fetch(binary(), binary(), binary()) ::
          {:ok, TelemetryDecomConfig.t()} | {:error, :not_configured}
  def fetch(organization_id, mission_id, spacecraft_id)
      when is_binary(organization_id) and is_binary(mission_id) and is_binary(spacecraft_id) do
    case list(organization_id, mission_id, [spacecraft_id]) do
      [config] -> {:ok, config}
      [] -> {:error, :not_configured}
    end
  end

  @doc "Loads the configurations of one bounded spacecraft batch (at most 100), keyed by spacecraft."
  @spec by_spacecraft(binary(), binary(), [binary()]) ::
          {:ok, %{optional(binary()) => TelemetryDecomConfig.t()}}
          | {:error, :batch_bounds_exceeded}
  def by_spacecraft(organization_id, mission_id, spacecraft_ids)
      when is_binary(organization_id) and is_binary(mission_id) and is_list(spacecraft_ids) do
    ids = Enum.take(spacecraft_ids, 101)

    if length(ids) <= 100 and Enum.all?(ids, &(is_binary(&1) and &1 != "")) do
      configs =
        organization_id
        |> list(mission_id, ids)
        |> Map.new(&{&1.spacecraft_id, &1})

      {:ok, configs}
    else
      {:error, :batch_bounds_exceeded}
    end
  end

  @doc "Reads the requested spacecraft configurations, or all configured heads in scope."
  @spec list(binary(), binary(), [binary()] | nil) :: [TelemetryDecomConfig.t()]
  def list(org, mission, ids \\ nil) do
    rows =
      org
      |> heads(mission, ids)
      |> Enum.filter(&is_binary(&1.catalog_revision_id))
      |> Enum.sort_by(& &1.spacecraft_id)

    project(org, mission, rows)
  end

  defp heads(org, mission, nil), do: SpacecraftAssignments.list_latest(org, mission)

  defp heads(org, mission, ids),
    do: org |> SpacecraftAssignments.latest_many(mission, ids) |> Map.values()

  defp project(_org, _mission, []), do: []

  defp project(org, mission, rows) do
    fleet = ActiveBasis.applied_fleet(org, mission, Enum.map(rows, & &1.spacecraft_id))

    Enum.map(rows, &configuration(&1, fleet))
  end

  defp configuration(row, fleet) do
    attrs = %{
      organization_id: row.organization_id,
      mission_id: row.mission_id,
      spacecraft_id: row.spacecraft_id,
      configuration_version: row.version,
      catalog_revision_id: row.catalog_revision_id,
      handled_apids: row.document["handled_apids"] || [],
      source_endpoint_id: SourceEndpoints.managed_source_endpoint_id(row.spacecraft_id),
      enabled: row.document["telemetry_enabled"] == true,
      updated_at: row.inserted_at
    }

    attrs
    |> Map.merge(applied(attrs, row.configuration_revision_id, fleet))
    |> TelemetryDecomConfig.new()
  end

  defp applied(%{enabled: true, spacecraft_id: id}, revision, %{entries: entries} = fleet) do
    case entries[id] do
      %{"configuration_revision_id" => ^revision, "document" => %{"telemetry_enabled" => true}} ->
        %{
          applied_binding_set_id: fleet.activation.binding_set_id,
          applied_binding_set_version: fleet.activation.binding_set_version,
          applied_generation: fleet.activation.generation,
          applied_at: fleet.applied_at
        }

      _missing_or_different ->
        %{}
    end
  end

  defp applied(_attrs, _revision, _fleet), do: %{}
end
