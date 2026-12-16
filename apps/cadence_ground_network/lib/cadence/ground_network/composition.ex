defmodule Cadence.GroundNetwork.Composition do
  @moduledoc """
  What `Cadence.GroundNetwork.Supervisor` needs to start: the provider event ingestion's settings
  and the settings of the two maintenance sweepers (the daily predicted-pass runs and the retry
  sweep for failed ephemeris uploads).

  `new!/1` builds the value without reading application configuration; a composition built that
  way starts no sweeper unless its options enable one, so a tree a test starts by hand never
  duplicates the application's named processes. `from_application/1` captures the production
  values from `config :cadence_ground_network`, explicit options replacing captured ones.
  """

  @enforce_keys [
    :provider_event_ingestion_config,
    :pass_prediction_maintenance_config,
    :ephemeris_upload_retries_config
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          provider_event_ingestion_config: keyword(),
          pass_prediction_maintenance_config: keyword(),
          ephemeris_upload_retries_config: keyword()
        }

  @doc "Builds the Ground network composition from explicit options, reading no configuration."
  @spec new!(keyword()) :: t()
  def new!(opts \\ []) when is_list(opts) do
    %__MODULE__{
      provider_event_ingestion_config: Keyword.get(opts, :provider_event_ingestion_config, []),
      pass_prediction_maintenance_config:
        Keyword.get(opts, :pass_prediction_maintenance_config, enabled?: false),
      ephemeris_upload_retries_config:
        Keyword.get(opts, :ephemeris_upload_retries_config, enabled?: false)
    }
  end

  @doc "Captures the production Ground network composition; explicit options replace captured values."
  @spec from_application(keyword()) :: t()
  def from_application(opts \\ []) when is_list(opts) do
    [
      provider_event_ingestion_config:
        Application.get_env(:cadence_ground_network, :provider_event_ingestion, []),
      pass_prediction_maintenance_config:
        Application.get_env(:cadence_ground_network, :pass_prediction_maintenance, []),
      ephemeris_upload_retries_config:
        Application.get_env(:cadence_ground_network, :ephemeris_upload_retries, [])
    ]
    |> Keyword.merge(opts)
    |> new!()
  end
end
