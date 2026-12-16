# planes:home workspace
defmodule Cadence.Workspace.TestPorts do
  @moduledoc """
  The `Cadence.Platform.ExtensionPorts` implementation the Workspace app's own test run configures
  (`config :cadence_platform, :extension_ports, Cadence.Workspace.TestPorts` in this app's
  `config/test.exs`).

  The Workspace area owns the logical sources' modules, so this double answers with the deployment's real
  source-adapter policy (`config :cadence_workspace, :data_source_adapters`) and one definition per
  configured source. Data's registries behind the provider adapter and transport family keys are
  `Cadence.MissionRuntime.TestPorts`'. The real catalog (`Cadence.ExtensionCatalog`) lives in the root, so a
  test that needs installed applications, transport kinds or registered algorithms is a root test.
  """

  @behaviour Cadence.Platform.ExtensionPorts

  alias Cadence.Flight.DataSources.AdapterRegistry
  alias Cadence.MissionRuntime.TestPorts, as: DataPorts

  @impl true
  defdelegate registered_algorithms, to: DataPorts

  @impl true
  def adapter_policy do
    :cadence_workspace
    |> Application.get_env(:data_source_adapters, [])
    |> AdapterRegistry.policy()
  end

  @impl true
  def source_adapters do
    policy = adapter_policy()

    for {logical_source, config} <-
          Application.get_env(:cadence_workspace, :data_source_adapters, []),
        {:ok, definition} <-
          [AdapterRegistry.fetch_definition(logical_source, config[:version], policy)],
        do: definition
  end

  @impl true
  defdelegate provider_adapter_keys, to: DataPorts

  @impl true
  defdelegate transport_family_keys, to: DataPorts

  @impl true
  defdelegate fetch_transport_kind(key, version), to: DataPorts

  @impl true
  defdelegate available_applications_for_scope(scope), to: DataPorts
end
