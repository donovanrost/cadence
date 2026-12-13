defmodule Cadence.Reads.Readiness do
  @moduledoc """
  Mission setup readiness: six area tiles (fleet, catalog, comms, stations,
  data sources, apps) and findings grouped by cause, each with a typed fix
  target. The rules live in `Cadence.Reads.Readiness.Rules`.

  `evaluate/2` is unscoped and does Repo reads only (no PubSub, processes or
  caches) through each context's public read functions, so it can run inside a sandboxed change-set preview. `mission/2`
  authorizes first.
  """

  alias Cadence.Management.Applications.ApplicationInstallations
  alias Cadence.Management.Applications.SpacecraftConfiguration.{CatalogAuthority, Drafts}
  alias Cadence.Management.Catalog
  alias Cadence.Management.Spacecraft.SpacecraftStore
  alias Cadence.Management.SpacecraftTypes.SpacecraftTypeStore
  alias Cadence.Platform.Auth.Contracts.Scope
  alias Cadence.Platform.Missions
  alias Cadence.Platform.Policy

  alias Cadence.Management.Comms.{FramingDrift, RoutingRuleStore, TransportStore}
  alias Cadence.Management.GroundStations.GroundStationStore

  alias Cadence.Data.SourceHealth
  alias Cadence.Data.SourceHealth.Contracts.SourceHealthStatus
  alias Cadence.Management.SourceEndpoints
  alias Cadence.Reads.Applications.TelemetryDecomConfigs
  alias Cadence.Reads.PlanningSetup
  alias Cadence.Reads.Readiness.Rules

  @spec mission(Scope.t(), binary()) :: {:ok, map()} | {:error, term()}
  def mission(%Scope{organization_id: organization_id} = scope, mission_id)
      when is_binary(organization_id) and is_binary(mission_id) do
    with :ok <-
           Policy.authorize(scope, :operate_mission, %{
             organization_id: organization_id,
             mission_id: mission_id
           }),
         {:ok, _mission} <- Missions.fetch_mission(organization_id, mission_id) do
      {:ok, evaluate(organization_id, mission_id)}
    end
  end

  def mission(%Scope{}, _mission_id), do: {:error, :forbidden}

  @spec evaluate(binary(), binary()) :: map()
  def evaluate(organization_id, mission_id) do
    routing = RoutingRuleStore.readiness_counts(organization_id, mission_id)

    organization_id
    |> facts(mission_id, routing)
    |> Rules.build()
    |> Map.put(:evaluated_at, DateTime.utc_now())
  end

  defp facts(organization_id, mission_id, routing) do
    %{
      fleet: fleet(organization_id, mission_id, routing.without_routing),
      catalog: catalog(organization_id, mission_id),
      comms: %{
        transport_count: length(TransportStore.list_transports(organization_id, mission_id)),
        routing_rule_count: routing.routing_rule_count,
        framing_drift: FramingDrift.audit(organization_id, mission_id)
      },
      routing: routing,
      stations: %{
        count: length(GroundStationStore.list_ground_stations(organization_id, mission_id))
      },
      data_sources: %{
        statuses: data_source_statuses(organization_id, mission_id),
        missing_managed_endpoints: missing_managed_endpoints(organization_id, mission_id)
      },
      apps: apps(organization_id, mission_id),
      planning: PlanningSetup.setup(organization_id, mission_id)
    }
  end

  defp fleet(organization_id, mission_id, without_routing) do
    summary = SpacecraftStore.fleet_summary(organization_id, mission_id)
    profiles = SpacecraftTypeStore.list_spacecraft_types(organization_id, mission_id)
    latest = Map.new(profiles, &{&1.spacecraft_type_id, &1.version})

    drifted =
      Enum.filter(summary.profile_version_counts, fn count ->
        version = latest[count.spacecraft_type_id]
        is_integer(version) and count.spacecraft_type_version < version
      end)

    %{
      total: summary.total,
      missing_scid: summary.missing_scid,
      missing_profile: summary.missing_profile,
      without_routing: without_routing,
      drifted: drifted |> Enum.map(& &1.count) |> Enum.sum(),
      drifted_profile_ids: drifted |> Enum.map(& &1.spacecraft_type_id) |> Enum.uniq(),
      profile_count: length(profiles)
    }
  end

  defp catalog(organization_id, mission_id) do
    databases = Catalog.list_databases(organization_id, mission_id)
    revisions = Catalog.list_revisions(organization_id, mission_id)

    %{
      database_count: length(databases),
      revision_count: length(revisions),
      latest_label: latest_label(organization_id, mission_id, List.first(revisions)),
      # DECISIONS #65: spacecraft not yet on the catalog their profile sets.
      not_converged: CatalogAuthority.mismatches(organization_id, mission_id)
    }
  end

  # "rev N" for catalog revisions; "rN" is reserved for mission config revisions.
  defp latest_label(_organization_id, _mission_id, nil), do: nil

  defp latest_label(organization_id, mission_id, %{catalog_revision_id: id, revision_number: n}) do
    used_by =
      organization_id
      |> Drafts.catalog_usage_entries(mission_id)
      |> Enum.count(&(&1.catalog_revision_id == id))

    if used_by > 0, do: "rev #{n} · used by #{used_by} spacecraft", else: "rev #{n}"
  end

  # #1191: a craft's telemetry binds its managed source endpoint, where routed downlink lands.
  # Telemetry on with no such endpoint means its downlink has nowhere to land. Two reads for the
  # whole mission: the configurations, then the managed endpoints that exist among them.
  defp missing_managed_endpoints(organization_id, mission_id) do
    enabled =
      for config <- TelemetryDecomConfigs.list(organization_id, mission_id),
          config.enabled,
          do: config.spacecraft_id

    existing =
      mission_id
      |> SourceEndpoints.existing_source_endpoint_ids(
        Enum.map(enabled, &SourceEndpoints.managed_source_endpoint_id/1)
      )
      |> MapSet.new()

    enabled
    |> Enum.reject(&MapSet.member?(existing, SourceEndpoints.managed_source_endpoint_id(&1)))
    |> Enum.sort()
    |> Enum.map(&%{spacecraft_id: &1})
  end

  defp data_source_statuses(organization_id, mission_id) do
    organization_id
    |> SourceHealth.list_source_health_statuses(mission_id)
    |> Enum.filter(fn %SourceHealthStatus{replay_run_id: replay} -> is_nil(replay) end)
    # Health as classified now: a read-derived status older than its short window reads unknown,
    # so one slow read doesn't leave a blocker on Now for a day (qa/api-ops 11-14).
    |> Enum.map(
      &%{
        data_source_id: &1.data_source_id,
        health: SourceHealth.classify_status(&1).source_health
      }
    )
  end

  defp apps(organization_id, mission_id) do
    installed =
      organization_id
      |> ApplicationInstallations.settings_application_keys(mission_id)
      |> MapSet.new()

    available = Cadence.ExtensionCatalog.available_applications_for_scope(:mission)

    %{
      installed_count: Enum.count(available, &MapSet.member?(installed, &1.application_key)),
      available_count: length(available),
      missing:
        available
        |> Enum.reject(&MapSet.member?(installed, &1.application_key))
        |> Enum.map(
          &%{key: &1.application_key, name: &1.display_name, description: &1.description}
        )
    }
  end
end
