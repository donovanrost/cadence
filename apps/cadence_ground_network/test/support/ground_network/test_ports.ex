# planes:home ground_network
defmodule Cadence.GroundNetwork.TestPorts do
  @moduledoc """
  The `Cadence.Platform.ExtensionPorts` implementation the Ground network app's own test run
  configures (`config :cadence_platform, :extension_ports, Cadence.GroundNetwork.TestPorts` in
  `config/test.exs`).

  A transport or profile names a provider adapter and a transport family, and the real registries
  are the Mission runtime's and the Commanding area's, which this app must not see: this double
  answers with the first-party keys those registries hold, so the tests decode the same names.
  Everything else is the Mission runtime's double.
  """

  @behaviour Cadence.Platform.ExtensionPorts

  alias Cadence.MissionRuntime.TestPorts

  @impl true
  defdelegate registered_algorithms, to: TestPorts

  @impl true
  defdelegate adapter_policy, to: TestPorts

  @impl true
  defdelegate source_adapters, to: TestPorts

  @impl true
  defdelegate provider_adapter_keys, to: TestPorts

  @impl true
  def transport_family_keys, do: [:heartbeat_monitor, :uplink_gateway]

  @impl true
  defdelegate fetch_transport_kind(key, version), to: TestPorts

  @impl true
  defdelegate available_applications_for_scope(scope), to: TestPorts
end
