defmodule Cadence.DataConnections.Supervisor do
  @moduledoc """
  Data connections' processes: the data source probe scheduler, when it is enabled and the root
  starts with shared resources.
  """

  use Supervisor

  alias Cadence.DataConnections.Supervisor.Composition

  @spec start_link(keyword()) :: Supervisor.on_start()
  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    %Composition{} = composition = Keyword.fetch!(opts, :composition)

    children =
      if Keyword.get(opts, :start_shared_resources?, true),
        do: probe_scheduler_children(composition),
        else: []

    Supervisor.init(children, strategy: :one_for_one)
  end

  defp probe_scheduler_children(%Composition{} = composition) do
    config = composition.data_source_probe_scheduler_config

    if Keyword.get(config, :enabled?, false) do
      [{Cadence.DataConnections.DataSourceOperations.ProbeScheduler, config}]
    else
      []
    end
  end
end
