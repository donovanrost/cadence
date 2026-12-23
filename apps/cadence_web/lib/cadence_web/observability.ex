defmodule CadenceWeb.Observability do
  @moduledoc """
  Operational observability setup for the Cadence web application.
  """

  alias CadenceWeb.Observability.Area

  @spec setup_web_tracing() :: :ok
  def setup_web_tracing do
    :ok = OpentelemetryBandit.setup()
    :ok = OpentelemetryPhoenix.setup(adapter: :bandit, liveview: false)
    Area.attach()
  end
end
