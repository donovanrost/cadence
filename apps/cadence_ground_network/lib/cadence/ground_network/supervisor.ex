defmodule Cadence.GroundNetwork.Supervisor do
  @moduledoc """
  Ground network's processes: the provider event ingestion (unless the root starts without shared
  resources), and what the application starts around it: the boot check of the provider outbound
  allowlist (`boot_check!/0`) and the two maintenance sweepers (`maintenance_children/0`).
  """

  use Supervisor

  alias Cadence.GroundNetwork.Providers.Clients.OutboundGuard
  alias Cadence.GroundNetwork.Supervisor.Composition

  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    %Composition{} = composition = Keyword.fetch!(opts, :composition)

    children =
      if Keyword.get(opts, :start_shared_resources?, true),
        do: provider_event_ingestion_children(composition),
        else: []

    Supervisor.init(children, strategy: :one_for_one)
  end

  @doc """
  Validates the provider outbound allowlist: a malformed or too-wide one stops the node at boot,
  not on each call.
  """
  @spec boot_check!() :: :ok
  def boot_check!, do: OutboundGuard.validate_config!()

  @doc """
  The two sweepers that enqueue durable jobs: the daily predicted-pass extension and prune (#891)
  and the retry sweep for failed ephemeris uploads (#968). The application starts them after the
  area supervisors.
  """
  @spec maintenance_children() :: [tuple()]
  def maintenance_children, do: pass_prediction_children() ++ ephemeris_upload_children()

  defp provider_event_ingestion_children(%Composition{} = composition) do
    config = composition.provider_event_ingestion_config

    if Keyword.get(config, :enabled, true) do
      [
        {Cadence.GroundNetwork.ProviderEvents.IngestionSupervisor,
         Keyword.delete(config, :enabled)}
      ]
    else
      []
    end
  end

  defp pass_prediction_children do
    config = Application.get_env(:cadence_control, :pass_prediction_maintenance, [])

    if Keyword.get(config, :enabled?, true),
      do: [{Cadence.GroundNetwork.PassPrediction.Maintenance, Keyword.delete(config, :enabled?)}],
      else: []
  end

  defp ephemeris_upload_children do
    config = Application.get_env(:cadence_control, :ephemeris_upload_retries, [])

    if Keyword.get(config, :enabled?, true),
      do: [
        {Cadence.GroundNetwork.Providers.EphemerisUploads.Retrier,
         Keyword.delete(config, :enabled?)}
      ],
      else: []
  end
end
