defmodule Cadence.Platform.ExtensionPorts do
  @moduledoc """
  What the planes and Reads ask the extension catalog for. The catalog validates packages across
  Data, Management and Control registries, so it lives in composition; a layer reaches it only
  through this port. The functions here resolve the configured implementation
  (`Cadence.ExtensionCatalog`) and call it, so no layer names a composition module.

  Return types that belong to another layer (application and transport-kind definitions) are
  structs the caller reads by field; this module names none of them.

  Inversion (DEC-SP-4): config :cadence_platform, :extension_ports
  """

  @doc "The registered semantic algorithms a plan decoder binds against."
  @callback registered_algorithms() :: map()

  @doc "The deployment's source-adapter policy."
  @callback adapter_policy() :: term()

  @doc "The valid source-adapter definitions of the installed extension packages."
  @callback source_adapters() :: [struct()]

  @doc "Provider adapter keys."
  @callback provider_adapter_keys() :: [atom()]

  @doc "Transport family keys."
  @callback transport_family_keys() :: [atom()]

  @doc "The latest (or given) version of a transport kind, by key."
  @callback fetch_transport_kind(binary(), pos_integer() | :latest | nil) ::
              {:ok, struct()} | {:error, atom()}

  @doc "The applications installable in `scope` that are available now."
  @callback available_applications_for_scope(atom()) :: [struct()]

  @doc "The configured implementation."
  @spec impl() :: module()
  def impl, do: Application.fetch_env!(:cadence_platform, :extension_ports)

  @doc "See `c:registered_algorithms/0`."
  @spec registered_algorithms() :: map()
  def registered_algorithms, do: impl().registered_algorithms()

  @doc "See `c:adapter_policy/0`."
  @spec adapter_policy() :: term()
  def adapter_policy, do: impl().adapter_policy()

  @doc "See `c:source_adapters/0`."
  @spec source_adapters() :: [struct()]
  def source_adapters, do: impl().source_adapters()

  @doc "See `c:provider_adapter_keys/0`."
  @spec provider_adapter_keys() :: [atom()]
  def provider_adapter_keys, do: impl().provider_adapter_keys()

  @doc "See `c:transport_family_keys/0`."
  @spec transport_family_keys() :: [atom()]
  def transport_family_keys, do: impl().transport_family_keys()

  @doc "See `c:fetch_transport_kind/2`."
  @spec fetch_transport_kind(binary(), pos_integer() | :latest | nil) ::
          {:ok, struct()} | {:error, atom()}
  def fetch_transport_kind(key, version \\ :latest), do: impl().fetch_transport_kind(key, version)

  @doc "See `c:available_applications_for_scope/1`."
  @spec available_applications_for_scope(atom()) :: [struct()]
  def available_applications_for_scope(scope), do: impl().available_applications_for_scope(scope)
end
