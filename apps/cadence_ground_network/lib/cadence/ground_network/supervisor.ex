defmodule Cadence.GroundNetwork.Supervisor do
  @moduledoc """
  Ground network's processes: the provider event ingestion (unless the root starts without shared
  resources) and the two maintenance sweepers that enqueue durable jobs, the daily predicted-pass
  extension and prune (#891) and the retry sweep for failed ephemeris uploads (#968).

  The application starts it once (`Cadence.GroundNetwork.Application`), named
  `#{inspect(__MODULE__)}`; a test that needs a tree of its own starts one unnamed (`name: nil`).
  Drain stops the event ingestion by its child id (`Cadence.RootComposition.drain_order/1`); the
  sweepers are not drained.
  """

  use Supervisor

  alias Cadence.GroundNetwork.Composition
  alias Cadence.GroundNetwork.PassPrediction.Maintenance
  alias Cadence.GroundNetwork.ProviderEvents.IngestionSupervisor
  alias Cadence.GroundNetwork.Providers.Clients.OutboundGuard
  alias Cadence.GroundNetwork.Providers.EphemerisUploads.Retrier

  @doc "The name the application's supervisor registers under."
  @spec name() :: atom()
  def name, do: __MODULE__

  @doc "The child id of the provider event ingestion under this supervisor, which drain stops."
  @spec ingestion_supervisor_id() :: module()
  def ingestion_supervisor_id, do: IngestionSupervisor

  @doc """
  Starts the tree. Options: `:composition` (a `Cadence.GroundNetwork.Composition`),
  `:start_shared_resources?` (default true) and `:name` (default `#{inspect(__MODULE__)}`; `nil`
  starts it unnamed).
  """
  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts) do
    case Keyword.get(opts, :name, name()) do
      nil -> Supervisor.start_link(__MODULE__, opts)
      name -> Supervisor.start_link(__MODULE__, opts, name: name)
    end
  end

  @impl true
  def init(opts) do
    %Composition{} = composition = Keyword.fetch!(opts, :composition)

    ingestion =
      if Keyword.get(opts, :start_shared_resources?, true),
        do: provider_event_ingestion_children(composition),
        else: []

    Supervisor.init(ingestion ++ maintenance_children(composition), strategy: :one_for_one)
  end

  @doc """
  Validates the provider outbound allowlist: a malformed or too-wide one stops the node at boot,
  not on each call.
  """
  @spec boot_check!() :: :ok
  def boot_check!, do: OutboundGuard.validate_config!()

  defp provider_event_ingestion_children(%Composition{} = composition) do
    config = composition.provider_event_ingestion_config

    if Keyword.get(config, :enabled, true),
      do: [{IngestionSupervisor, Keyword.delete(config, :enabled)}],
      else: []
  end

  defp maintenance_children(%Composition{} = composition) do
    sweeper(Maintenance, composition.pass_prediction_maintenance_config) ++
      sweeper(Retrier, composition.ephemeris_upload_retries_config)
  end

  defp sweeper(module, config) do
    if Keyword.get(config, :enabled?, true),
      do: [{module, Keyword.delete(config, :enabled?)}],
      else: []
  end
end
