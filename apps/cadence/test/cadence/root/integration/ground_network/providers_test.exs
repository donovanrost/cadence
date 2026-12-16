# planes:home root
# Runs missions and contact settlers on Telemetry's runtime case and Commanding's RunningMissionsTestSupport,
# several areas' test support: an integration test (DEC-ORCH-29).
defmodule Cadence.GroundNetwork.ProviderSetupTest do
  use Cadence.ConfigCase, async: false, support: Cadence.RunningMissionsTestSupport
  alias Cadence.Fleet.Spacecraft.SpacecraftStore
  alias Cadence.GroundNetwork.GroundStations.Contracts.GroundStation
  alias Cadence.GroundNetwork.GroundStations.GroundStationStore
  alias Cadence.GroundNetwork.ProviderCredentialResolver
  alias Cadence.GroundNetwork.Providers
  alias Cadence.GroundNetwork.Providers.Contracts.ProviderError
  alias Cadence.GroundNetwork.ProviderSetup
  alias Cadence.GroundNetwork.ProviderSetup.Contracts.MissionProvider
  alias Cadence.TestSupport.FakeProviderClient

  setup do
    %{organization: organization, mission: mission} =
      persist_mission_scope("org-provider-test", "mission-provider-test")

    %{organization: organization, mission: mission}
  end

  describe "mission provider persistence" do
    test "persists, versions, lists, scopes, and archives setup", %{
      organization: organization,
      mission: mission
    } do
      provider = provider_fixture(mission.mission_id)

      assert {:ok, persisted} =
               ProviderSetup.persist_provider(
                 organization.organization_id,
                 provider
               )

      assert persisted.organization_id == organization.organization_id
      assert persisted.version == 1
      assert persisted.credential_ref == "config://simulator-test"
      refute inspect(persisted) =~ "super-secret-token"

      assert [listed] =
               ProviderSetup.list_providers(
                 organization.organization_id,
                 mission.mission_id
               )

      assert listed.provider_id == provider.provider_id

      assert {:error, :mission_provider_not_found} =
               ProviderSetup.fetch_provider(
                 "another-org",
                 mission.mission_id,
                 provider.provider_id
               )

      assert {:ok, version_two} =
               ProviderSetup.version_provider(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id,
                 %{
                   display_name: "Simulator Staging",
                   environment_ref: "staging"
                 }
               )

      assert version_two.version == 2
      assert version_two.display_name == "Simulator Staging"
      assert version_two.capabilities_document == %{}
      assert version_two.inventory_sync_document == %{}

      assert {:ok, version_one} =
               ProviderSetup.fetch_provider_version(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id,
                 1
               )

      assert version_one.display_name == "Ground Network Simulator"

      assert [^version_two] =
               ProviderSetup.list_providers(
                 organization.organization_id,
                 mission.mission_id
               )

      assert {:ok, archived} =
               ProviderSetup.archive_provider(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id
               )

      assert archived.version == 3
      assert archived.lifecycle_state == :archived

      assert ProviderSetup.list_providers(
               organization.organization_id,
               mission.mission_id
             ) == []

      assert {:error, :mission_provider_not_found} =
               ProviderSetup.fetch_provider(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id
               )
    end

    test "rejects invalid base URLs and unsupported provider types", %{
      organization: organization,
      mission: mission
    } do
      invalid_url = provider_fixture(mission.mission_id, base_url: "tcp://127.0.0.1:4101")

      assert {:error, :invalid_provider_base_url} =
               ProviderSetup.persist_provider(
                 organization.organization_id,
                 invalid_url
               )

      provider = provider_fixture(mission.mission_id)

      assert {:ok, persisted} =
               ProviderSetup.persist_provider(
                 organization.organization_id,
                 provider
               )

      assert {:error, {:invalid_mission_provider, message}} =
               ProviderSetup.version_provider(
                 organization.organization_id,
                 mission.mission_id,
                 persisted.provider_id,
                 %{provider_type: "unknown"}
               )

      assert message =~ "unsupported provider_type"
    end
  end

  describe "validation and inventory synchronization" do
    test "a synced station's reported location lands beside the mission's, never over it (#890)",
         %{organization: organization, mission: mission} do
      provider = persist_provider!(organization.organization_id, mission.mission_id)

      {:ok, _station} =
        GroundStationStore.persist_ground_station(
          organization.organization_id,
          GroundStation.new(%{
            ground_station_id: "station-alpha",
            mission_id: mission.mission_id,
            display_name: "Station Alpha"
          })
        )

      location = %{"latitude_deg" => 64.8, "longitude_deg" => -147.7, "height_m" => 200}

      assert {:ok, _synced} =
               Providers.sync_provider(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id,
                 client: FakeProviderClient,
                 credential_resolver: &test_credential_resolver/1,
                 spacecraft_response: {:ok, []},
                 ground_stations_response:
                   {:ok, [%{"id" => "station-alpha", "location" => location}]},
                 now: ~U[2026-07-14 12:00:00.000000Z]
               )

      assert {:ok, station} =
               GroundStationStore.fetch_ground_station(
                 organization.organization_id,
                 mission.mission_id,
                 "station-alpha"
               )

      assert station.location == nil

      assert %{latitude_deg: 64.8, longitude_deg: -147.7, height_m: 200.0} =
               station.provider_location

      assert station.provider_location.provider_id == provider.provider_id
    end

    test "validates capabilities and stores bounded provider-owned inventory without creating spacecraft",
         %{organization: organization, mission: mission} do
      provider = persist_provider!(organization.organization_id, mission.mission_id)
      checked_at = ~U[2026-07-14 12:00:00.000000Z]

      assert {:ok, validated} =
               Providers.validate_provider(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id,
                 client: FakeProviderClient,
                 credential_resolver: &test_credential_resolver/1,
                 now: checked_at
               )

      assert validated.version == 1
      assert validated.last_validated_at == checked_at
      assert get_in(validated.metadata, ["control_plane", "status"]) == "healthy"
      assert get_in(validated.capabilities_document, ["operations", "inventory_discovery"])

      inventory =
        Enum.map(1..501, fn index ->
          %{"id" => "SC-#{index}", "display_name" => "Provider craft #{index}"}
        end)

      assert SpacecraftStore.list_spacecraft(
               organization.organization_id,
               mission.mission_id
             ) == []

      assert {:ok, synced} =
               Providers.sync_provider(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id,
                 client: FakeProviderClient,
                 credential_resolver: &test_credential_resolver/1,
                 spacecraft_response: {:ok, inventory},
                 ground_stations_response:
                   {:ok, [%{"id" => "station-alpha", "name" => "Station Alpha"}]},
                 now: checked_at
               )

      assert synced.version == 1
      assert synced.last_synced_at == checked_at
      assert get_in(synced.metadata, ["sync", "status"]) == "healthy"
      assert get_in(synced.inventory_sync_document, ["spacecraft", "total_count"]) == 501
      assert get_in(synced.inventory_sync_document, ["spacecraft", "cached_count"]) == 500
      assert get_in(synced.inventory_sync_document, ["spacecraft", "truncated"])
      assert length(get_in(synced.inventory_sync_document, ["service_profiles", "items"])) == 1
      assert length(get_in(synced.inventory_sync_document, ["delivery_profiles", "items"])) == 1

      assert SpacecraftStore.list_spacecraft(
               organization.organization_id,
               mission.mission_id
             ) == []

      assert [_single_version] =
               ProviderSetup.list_provider_versions(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id
               )

      assert {:ok, context} =
               Providers.provider_context(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id
               )

      assert context.provider_ref == provider.provider_id
      assert context.client_key == "simulator_http"
      assert context.capabilities.operations.inventory_discovery
    end

    test "records sanitized control-plane failures", %{
      organization: organization,
      mission: mission
    } do
      provider = persist_provider!(organization.organization_id, mission.mission_id)

      error =
        ProviderError.from_response(401, %{
          "error" => %{"code" => "authentication_failed", "detail" => "token rejected"}
        })

      assert {:error, ^error} =
               Providers.validate_provider(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id,
                 client: FakeProviderClient,
                 credential_resolver: &test_credential_resolver/1,
                 validate_response: {:error, error}
               )

      assert {:ok, failed} =
               ProviderSetup.fetch_provider(
                 organization.organization_id,
                 mission.mission_id,
                 provider.provider_id
               )

      assert get_in(failed.metadata, ["control_plane", "status"]) == "failed"
      assert get_in(failed.metadata, ["control_plane", "error", "detail"]) == "token rejected"
      refute inspect(failed.metadata) =~ "super-secret-token"
    end
  end

  describe "credential references" do
    test "resolves configured and environment-backed secrets without accepting literals" do
      resolver =
        ProviderCredentialResolver.resolver(
          provider_credential_configuration: %{
            local: [enabled: true],
            credentials: %{"simulator" => "configured"}
          },
          env_reader: fn "CADENCE_PROVIDER_TEST_TOKEN" -> "environment" end
        )

      assert resolver.("config://simulator") == {:ok, "configured"}

      assert resolver.("env://CADENCE_PROVIDER_TEST_TOKEN") == {:ok, "environment"}

      assert {:error, {:unsupported_credential_reference, "literal-secret"}} =
               resolver.("literal-secret")
    end
  end

  defp persist_provider!(organization_id, mission_id) do
    provider = provider_fixture(mission_id)

    {:ok, persisted} =
      ProviderSetup.persist_provider(organization_id, provider)

    persisted
  end

  defp provider_fixture(mission_id, opts \\ []) do
    MissionProvider.new(%{
      mission_id: mission_id,
      display_name: Keyword.get(opts, :display_name, "Ground Network Simulator"),
      provider_type: :simulator,
      client_key: :simulator_http,
      base_url: Keyword.get(opts, :base_url, "http://127.0.0.1:4101"),
      credential_ref: "config://simulator-test",
      environment_ref: "local-demo"
    })
  end

  defp test_credential_resolver("config://simulator-test"),
    do: {:ok, "super-secret-token"}

  defp test_credential_resolver(reference),
    do: {:error, {:credential_reference_not_found, reference}}
end
