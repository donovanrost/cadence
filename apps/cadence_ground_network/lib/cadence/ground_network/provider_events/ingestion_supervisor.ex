defmodule Cadence.GroundNetwork.ProviderEvents.IngestionSupervisor do
  @moduledoc "Single bounded worker lane for provider event polling and processing."

  use Supervisor

  alias Cadence.GroundNetwork.ProviderEvents.{Poller, Processor}

  def start_link(opts) when is_list(opts) do
    name = Keyword.get(opts, :name, __MODULE__)
    Supervisor.start_link(__MODULE__, opts, name: name)
  end

  @impl true
  def init(opts) do
    children = [
      {Poller, Keyword.get(opts, :poller, [])},
      {Processor, Keyword.get(opts, :processor, [])}
    ]

    Supervisor.init(children, strategy: :one_for_one)
  end
end
