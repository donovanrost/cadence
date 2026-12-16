defmodule Cadence.Control.DataConnectionsSupervisor.Composition do
  @moduledoc """
  What `Cadence.Control.DataConnectionsSupervisor` needs to start: the data source probe
  scheduler's settings.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones.
  """

  @enforce_keys [:data_source_probe_scheduler_config]
  defstruct @enforce_keys

  @type t :: %__MODULE__{data_source_probe_scheduler_config: keyword()}

  @doc "Builds the Data connections composition from explicit options, reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    %__MODULE__{
      data_source_probe_scheduler_config:
        Keyword.get(opts, :data_source_probe_scheduler_config, [])
    }
  end

  @doc "Captures the production Data connections composition; explicit options replace captured values."
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    [
      data_source_probe_scheduler_config:
        Application.get_env(:cadence_control, :data_source_probe_scheduler, [])
    ]
    |> Keyword.merge(opts)
    |> new!()
  end
end
