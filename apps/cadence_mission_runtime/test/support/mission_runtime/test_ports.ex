defmodule Cadence.MissionRuntime.TestPorts do
  @moduledoc """
  The `Cadence.Platform.ExtensionPorts` implementation a test run above Data configures when it
  needs Data's real registries (`config :cadence_platform, :extension_ports, Cadence.MissionRuntime.TestPorts`
  in the Control app's `config/test.exs`).

  `Cadence.Platform.TestPorts` answers with empty registries. The provider adapter keys and the
  transport family keys are Data's own registries, so this double reads them; everything else is
  Platform's double. The real catalog (`Cadence.ExtensionCatalog`) lives in the root, so a test
  that needs installed applications, transport kinds or registered algorithms is a root test.
  """

  @behaviour Cadence.Platform.ExtensionPorts

  alias Cadence.MissionRuntime.Capabilities.Registry, as: CapabilityRegistry
  alias Cadence.MissionRuntime.ProviderAdapters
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
