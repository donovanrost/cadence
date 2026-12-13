defmodule Cadence.Control.TestPorts do
  @moduledoc """
  The `Cadence.Platform.ExtensionPorts` implementation the Control app's own test run configures
  (`config :cadence_platform, :extension_ports, Cadence.Control.TestPorts` in `config/test.exs`).

  `Cadence.Platform.TestPorts` answers with empty registries. Control sits on Data, so the
  provider adapter keys and transport family keys are Data's real registries; everything else is
  Platform's double. The real catalog (`Cadence.ExtensionCatalog`) lives in the root, so a test
  that needs installed applications, transport kinds or registered algorithms is a root test.
  """

  @behaviour Cadence.Platform.ExtensionPorts

  alias Cadence.Data.Capabilities.Registry, as: CapabilityRegistry
  alias Cadence.Data.ProviderAdapters
  alias Cadence.Platform.TestPorts

  @impl true
  defdelegate registered_algorithms, to: TestPorts

  @impl true
  defdelegate adapter_policy, to: TestPorts

  @impl true
  defdelegate source_adapters, to: TestPorts

  @impl true
  def provider_adapter_keys, do: ProviderAdapters.adapter_keys()

  @impl true
  def transport_family_keys, do: CapabilityRegistry.transport_family_keys()

  @impl true
  defdelegate fetch_transport_kind(key, version), to: TestPorts

  @impl true
  defdelegate available_applications_for_scope(scope), to: TestPorts
end
