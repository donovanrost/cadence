defmodule Cadence.Control.FleetSupervisor.Composition do
  @moduledoc """
  What `Cadence.Control.FleetSupervisor` needs to start: the process namespace of the mission
  control tree and the runtime's namespace that mission trees push work into.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values (Fleet reads none). The runtime process namespace comes from the
  mission runtime's composition and is passed in by the root composition.
  """

  alias Cadence.Control.FleetSupervisor.ProcessNamespace
  alias Cadence.MissionRuntime.ProcessNamespace, as: RuntimeProcessNamespace

  @enforce_keys [:process_namespace, :runtime_process_namespace]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          process_namespace: ProcessNamespace.t(),
          runtime_process_namespace: RuntimeProcessNamespace.t()
        }

  @doc "Builds the Fleet composition from explicit options (`:fleet_process_namespace`, `:runtime_process_namespace`), reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    %__MODULE__{
      process_namespace:
        Keyword.get_lazy(opts, :fleet_process_namespace, &ProcessNamespace.default/0),
      runtime_process_namespace:
        Keyword.get_lazy(opts, :runtime_process_namespace, &RuntimeProcessNamespace.default/0)
    }
  end

  @doc "Captures the production Fleet composition; explicit options replace captured values."
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts), do: new!(opts)
end
