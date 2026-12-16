defmodule Cadence.GroundNetwork.LinkProfiles.Contracts.KnownAtom do
  @moduledoc """
  Closed vocabularies of the authored contact setup (directions, selection roles, target scopes,
  versioned-resource states, and the adapter and transport-family keys the deployment registers):
  a persisted string becomes its atom, anything else raises.

  The adapter and family keys come from `Cadence.Platform.ExtensionPorts`, so management never reads the
  data plane's registries.
  """

  alias Cadence.Platform.ExtensionPorts

  @directions %{
    "uplink" => :uplink,
    "downlink" => :downlink
  }

  @selection_roles %{
    "selected" => :selected,
    "candidate" => :candidate,
    "contributing" => :contributing
  }

  @versioned_resource_lifecycle_states %{
    "active" => :active,
    "deleted" => :deleted
  }

  @target_scopes %{
    "path" => :path,
    "transport" => :transport
  }

  @spec direction!(atom() | binary()) :: :uplink | :downlink
  def direction!(value), do: normalize_known_atom!(value, @directions, :direction)

  @spec selection_role!(atom() | binary()) :: :selected | :candidate | :contributing
  def selection_role!(value), do: normalize_known_atom!(value, @selection_roles, :selection_role)

  @spec versioned_resource_lifecycle_state!(atom() | binary()) :: :active | :deleted
  def versioned_resource_lifecycle_state!(value) do
    normalize_known_atom!(value, @versioned_resource_lifecycle_states, :lifecycle_state)
  end

  @spec target_scope!(atom() | binary()) :: :path | :transport
  def target_scope!(value), do: normalize_known_atom!(value, @target_scopes, :target_scope)

  @spec provider_adapter_key!(atom() | binary()) :: atom()
  def provider_adapter_key!(value) do
    normalize_known_atom!(value, keys(ExtensionPorts.provider_adapter_keys()), :adapter_key)
  end

  @spec transport_family_key!(atom() | binary()) :: atom()
  def transport_family_key!(value) do
    normalize_known_atom!(value, keys(ExtensionPorts.transport_family_keys()), :family_key)
  end

  defp keys(atoms), do: Map.new(atoms, &{Atom.to_string(&1), &1})

  defp normalize_known_atom!(value, mapping, field) when is_atom(value) do
    if value in Map.values(mapping) do
      value
    else
      raise ArgumentError, "unsupported #{field}: #{inspect(value)}"
    end
  end

  defp normalize_known_atom!(value, mapping, field) when is_binary(value) do
    case Map.fetch(mapping, value) do
      {:ok, normalized} ->
        normalized

      :error ->
        raise ArgumentError, "unsupported #{field}: #{inspect(value)}"
    end
  end

  defp normalize_known_atom!(value, _mapping, field) do
    raise ArgumentError, "unsupported #{field}: #{inspect(value)}"
  end
end
