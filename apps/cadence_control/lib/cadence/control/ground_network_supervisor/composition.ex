defmodule Cadence.Control.GroundNetworkSupervisor.Composition do
  @moduledoc """
  What `Cadence.Control.GroundNetworkSupervisor` needs to start: the provider event ingestion's
  settings.

  `new!/1` builds the value without reading application configuration; `from_application/1`
  captures the production values from it, explicit options replacing captured ones.
  """

  @enforce_keys [:provider_event_ingestion_config]
  defstruct @enforce_keys

  @type t :: %__MODULE__{provider_event_ingestion_config: keyword()}

  @doc "Builds the Ground network composition from explicit options, reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    %__MODULE__{
      provider_event_ingestion_config: Keyword.get(opts, :provider_event_ingestion_config, [])
    }
  end

  @doc "Captures the production Ground network composition; explicit options replace captured values."
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    [
      provider_event_ingestion_config:
        Application.get_env(:cadence_control, :provider_event_ingestion, [])
    ]
    |> Keyword.merge(opts)
    |> new!()
  end
end
