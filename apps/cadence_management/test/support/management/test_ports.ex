# planes:home management
defmodule Cadence.Management.TestPorts do
  @moduledoc """
  The `Cadence.Platform.ExtensionPorts` implementation the Management app's own test run configures
  (`config :cadence_platform, :extension_ports, Cadence.Management.TestPorts` in `config/test.exs`).

  `Cadence.Platform.TestPorts` answers with empty registries. A Management profile or transport
  names a provider adapter and a transport family, and the real registries are Data's, which this
  app must not see: this double answers with the first-party keys those registries hold, so the
  Management tests decode the same names. Everything else is Platform's double.
  """

  @behaviour Cadence.Platform.ExtensionPorts

  alias Cadence.Platform.TestPorts

  @impl true
  defdelegate registered_algorithms, to: TestPorts

  @impl true
  defdelegate adapter_policy, to: TestPorts

  @impl true
  defdelegate source_adapters, to: TestPorts

  @impl true
  def provider_adapter_keys, do: [:tcp_socket]

  @impl true
  def transport_family_keys, do: [:heartbeat_monitor, :uplink_gateway]

  @impl true
  defdelegate fetch_transport_kind(key, version), to: TestPorts

  @impl true
  defdelegate available_applications_for_scope(scope), to: TestPorts
end
