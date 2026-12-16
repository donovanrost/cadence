defmodule Cadence.MissionRuntime.ProcessNamespace do
  @moduledoc """
  Explicit process addresses owned by one Runtime supervision root.

  Callers provide existing atoms so constructing a namespace never creates
  atoms dynamically. The default value preserves Cadence's production process
  names.
  """

  alias Cadence.Platform.ProcessNamespace, as: PlatformProcessNamespace

  @enforce_keys [:root_supervisor, :registry, :mission_supervisor, :capability_registry]
  defstruct [:root_supervisor, :registry, :mission_supervisor, :capability_registry]

  @type t :: %__MODULE__{
          root_supervisor: atom(),
          registry: atom(),
          mission_supervisor: atom(),
          capability_registry: atom()
        }

  @spec default() :: t()
  def default do
    %__MODULE__{
      root_supervisor: Cadence.MissionRuntime.Engine.Supervisor,
      registry: Cadence.MissionRuntime.Engine.Registry,
      mission_supervisor: Cadence.MissionRuntime.Engine.MissionSupervisor,
      capability_registry: Cadence.MissionRuntime.Engine.CapabilityRegistry
    }
  end

  @spec new!(keyword() | map()) :: t()
  def new!(attributes), do: PlatformProcessNamespace.new!(__MODULE__, attributes)

  @spec via(t(), term()) :: {:via, Registry, {atom(), term()}}
  def via(%__MODULE__{registry: registry}, key), do: PlatformProcessNamespace.via(registry, key)
end
