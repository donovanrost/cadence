defmodule Cadence.GroundNetwork.ProviderClientsTest do
  use ExUnit.Case, async: true

  alias Cadence.GroundNetwork.ProviderClients
  alias Cadence.GroundNetwork.ProviderClients.{Definition, SimulatorHTTP}
  alias Cadence.GroundNetwork.Providers.ProviderContext
  alias Cadence.Platform.Extensions.Contracts.ConfigurationDefinition

  test "publishes a typed provider connector and resolves its runtime client" do
    assert [{"Ground Network Simulator", "simulator"}] = ProviderClients.form_options()
    assert %Definition{} = definition = ProviderClients.default_definition()
    assert definition.version == 1
    assert definition.provider_type == :simulator
    assert definition.client_key == :simulator_http
    assert definition.module == SimulatorHTTP
    assert %ConfigurationDefinition{} = definition.configuration

    assert [section] = definition.configuration.sections
    assert section.id == "provider-account-control-plane-section"

    assert Enum.map(section.fields, & &1.field) == [
             :base_url,
             :region_ref,
             :environment_ref,
             :event_ingestion_mode
           ]

    assert {:ok, ^definition} = ProviderClients.fetch_definition("simulator")
    assert {:ok, ^definition} = ProviderClients.fetch_definition(:simulator)
    assert :ok = Definition.validate(definition)

    assert {:error, {:unsupported_provider_connector_version, "simulator", 2}} =
             ProviderClients.fetch_definition("simulator", 2)

    assert {:ok, SimulatorHTTP} =
             ProviderClients.fetch(%ProviderContext{client_key: "simulator_http"})

    assert {:error, {:unknown_provider_connector, "invented"}} =
             ProviderClients.fetch_definition("invented")
  end
end
