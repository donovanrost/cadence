defmodule Cadence.Platform.TestPorts do
  @moduledoc """
  The `Cadence.Platform.ExtensionPorts` implementation a lower layer's own test run configures
  (`config :cadence_platform, :extension_ports, Cadence.Platform.TestPorts` in that app's
  `config/test.exs`, S0 design 2.3). The real catalog (`Cadence.ExtensionCatalog`) lives in
  the composition root and names registries of every layer; a layer's suite below the root needs
  only what the layer asks of the port.

  It answers with empty registries and the four logical data sources of the deployment, so a plan
  decodes against no registered algorithms and a source's sampling kinds are checked against the
  same logical sources the root configures. Anything that needs real packages (transport kinds,
  applications, provider adapters) belongs to a test of a higher layer or the root.
  """

  @behaviour Cadence.Platform.ExtensionPorts

  alias Cadence.Flight.DataSources.AdapterRegistry

  @logical_sources [:telemetry, :limits, :operational_observables, :events]

  @impl true
  def registered_algorithms, do: %{}

  @impl true
  def adapter_policy do
    AdapterRegistry.policy(
      for source <- @logical_sources do
        {source,
         [
           version: 1,
           label: Atom.to_string(source),
           description: "Test double for the #{source} logical source.",
           module: __MODULE__,
           default_data_source_capabilities: %{}
         ]}
      end
    )
  end

  @impl true
  def source_adapters, do: []

  @impl true
  def provider_adapter_keys, do: []

  @impl true
  def transport_family_keys, do: []

  @impl true
  def fetch_transport_kind(_key, _version), do: {:error, :unknown_transport_kind}

  @impl true
  def available_applications_for_scope(_scope), do: []
end
