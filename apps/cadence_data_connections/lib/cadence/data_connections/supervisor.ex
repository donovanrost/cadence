defmodule Cadence.DataConnections.Supervisor do
  @moduledoc """
  Data connections' processes: the run-progress relay (R93) and the data source probe scheduler,
  when it is enabled; both start when the root starts with shared resources.

  The application starts it once (`Cadence.DataConnections.Application`), named
  `#{inspect(__MODULE__)}`; a test that needs a tree of its own starts one unnamed (`name: nil`).
  Drain stops the probe scheduler by its child id (`Cadence.RootComposition.drain_order/1`).
  """

  use Supervisor

  alias Cadence.DataConnections.Composition
  alias Cadence.DataConnections.DataSourceOperations.{ProbeScheduler, RunProgress}

  @doc "The name the application's supervisor registers under."
  @spec name() :: atom()
  def name, do: __MODULE__

  @doc "The child id of the probe scheduler under this supervisor, which drain stops."
  @spec probe_scheduler_id() :: module()
  def probe_scheduler_id, do: ProbeScheduler

  @doc """
  Starts the tree. Options: `:composition` (a `Cadence.DataConnections.Composition`),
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

    children =
      if Keyword.get(opts, :start_shared_resources?, true),
        do: [RunProgress | probe_scheduler_children(composition)],
        else: []

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp probe_scheduler_children(%Composition{} = composition) do
    config = composition.data_source_probe_scheduler_config

    if Keyword.get(config, :enabled?, false) do
      [{ProbeScheduler, config}]
    else
      []
    end
  end
end
