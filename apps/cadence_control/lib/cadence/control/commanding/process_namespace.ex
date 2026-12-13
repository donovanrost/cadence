defmodule Cadence.Control.Commanding.ProcessNamespace do
  @moduledoc """
  Explicit process addresses owned by one Commanding supervision root.

  Callers provide existing atoms or registered server names so constructing a
  namespace never creates atoms dynamically. The default value preserves
  Cadence's production process names.
  """

  alias Cadence.Platform.ProcessNamespace, as: PlatformProcessNamespace

  @enforce_keys [
    :root_supervisor,
    :registry,
    :lane_supervisor,
    :dispatcher,
    :verifier_scheduler
  ]
  defstruct [
    :root_supervisor,
    :registry,
    :lane_supervisor,
    :dispatcher,
    :verifier_scheduler
  ]

  @type registered_name :: PlatformProcessNamespace.registered_name()
  @type t :: %__MODULE__{
          root_supervisor: registered_name(),
          registry: atom(),
          lane_supervisor: registered_name(),
          dispatcher: registered_name(),
          verifier_scheduler: registered_name()
        }

  @spec default() :: t()
  def default do
    %__MODULE__{
      root_supervisor: Cadence.Control.Commanding.DispatchSupervisor,
      registry: Cadence.Control.Commanding.DispatchRegistry,
      lane_supervisor: Cadence.Control.Commanding.LaneDispatcherSupervisor,
      dispatcher: Cadence.Control.Commanding.Dispatcher,
      verifier_scheduler: Cadence.Control.Commanding.VerifierScheduler
    }
  end

  @spec new!(keyword() | map()) :: t()
  def new!(attributes),
    do: PlatformProcessNamespace.new!(__MODULE__, attributes, registered_names: true)

  @spec via(t(), term()) :: {:via, Registry, {atom(), term()}}
  def via(%__MODULE__{registry: registry}, key), do: PlatformProcessNamespace.via(registry, key)
end
