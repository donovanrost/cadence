defmodule Cadence.Fleet.ProcessNamespace do
  @moduledoc """
  Explicit process addresses owned by one Fleet mission-control tree.

  `registry` is the one registry every per-mission process of every area registers in (the
  mission control tree, the contact scheduler, the delivery listeners, the settlers); the
  `mission_supervisor` starts the per-mission trees and `mission_recovery` is the process that
  restarts the missions with an active generation. `root_supervisor` names Fleet's own supervisor (`Cadence.Fleet.Supervisor`), the root of the tree
  the registry and the mission supervisor run in.

  Callers provide existing atoms so constructing a namespace never creates atoms dynamically. The
  default value preserves Cadence's production process names.
  """

  alias Cadence.Platform.ProcessNamespace, as: PlatformProcessNamespace

  @enforce_keys [:root_supervisor, :registry, :mission_supervisor, :mission_recovery]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          root_supervisor: atom(),
          registry: atom(),
          mission_supervisor: atom(),
          mission_recovery: atom()
        }

  @spec default() :: t()
  def default do
    %__MODULE__{
      root_supervisor: Cadence.Fleet.Supervisor,
      registry: Cadence.Fleet.Registry,
      mission_supervisor: Cadence.Fleet.MissionSupervisor,
      mission_recovery: Cadence.Fleet.MissionControl.Recovery
    }
  end

  @spec new!(keyword() | map()) :: t()
  def new!(attributes), do: PlatformProcessNamespace.new!(__MODULE__, attributes)

  @spec via(t(), term()) :: {:via, Registry, {atom(), term()}}
  def via(%__MODULE__{registry: registry}, key), do: PlatformProcessNamespace.via(registry, key)
end
