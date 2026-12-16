defmodule Cadence.MissionRuntime.ProviderAdapters.TCPSocket.ConnectionStateSupervisor do
  @moduledoc false

  use Supervisor

  alias Cadence.MissionRuntime.ProviderAdapters.TCPSocket.{
    ConnectionStateQueue,
    ConnectionStateWriter
  }

  def start_link(opts), do: Supervisor.start_link(__MODULE__, opts)

  @impl true
  def init(opts) do
    opts = Keyword.put_new(opts, :name, ConnectionStateWriter)

    Supervisor.init(
      [{ConnectionStateQueue, opts}, {ConnectionStateWriter, opts}],
      strategy: :rest_for_one
    )
  end
end
