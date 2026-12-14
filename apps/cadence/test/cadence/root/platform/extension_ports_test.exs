defmodule Cadence.Platform.ExtensionPortsTest do
  use ExUnit.Case, async: false

  alias Cadence.Platform.ExtensionPorts

  defmodule Stub do
    @moduledoc false
    @behaviour ExtensionPorts

    @impl true
    def registered_algorithms, do: %{stub: true}
    @impl true
    def adapter_policy, do: :stub_policy
    @impl true
    def source_adapters, do: []
    @impl true
    def provider_adapter_keys, do: [:stub_adapter]
    @impl true
    def transport_family_keys, do: [:stub_family]
    @impl true
    def fetch_transport_kind(_key, _version), do: {:error, :stub}
    @impl true
    def available_applications_for_scope(_scope), do: []
  end

  test "resolves the configured catalog by default" do
    assert ExtensionPorts.impl() == Cadence.ExtensionCatalog

    assert ExtensionPorts.registered_algorithms() ==
             Cadence.ExtensionCatalog.registered_algorithms()

    assert ExtensionPorts.adapter_policy() == Cadence.ExtensionCatalog.adapter_policy()
  end

  test "a test implementation can be configured" do
    previous = Application.fetch_env!(:cadence_platform, :extension_ports)
    Application.put_env(:cadence_platform, :extension_ports, Stub)
    on_exit(fn -> Application.put_env(:cadence_platform, :extension_ports, previous) end)

    assert ExtensionPorts.registered_algorithms() == %{stub: true}
    assert ExtensionPorts.adapter_policy() == :stub_policy
    assert ExtensionPorts.provider_adapter_keys() == [:stub_adapter]
    assert ExtensionPorts.transport_family_keys() == [:stub_family]
    assert ExtensionPorts.fetch_transport_kind("x") == {:error, :stub}
    assert ExtensionPorts.available_applications_for_scope(:mission) == []
  end
end
