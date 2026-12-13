defmodule Cadence.Management.Supervisor do
  @moduledoc """
  The management layer's supervisor. Management has no process of its own: the password-check
  throttle and the mission-to-organization cache are Platform's, started by
  `Cadence.Platform.Supervisor`. The supervisor stays so the layer has a restart domain and a
  boot-isolation check (it starts with Platform only), ready for the first management process.
  """

  use Supervisor

  def start_link(opts \\ []) do
    Supervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    Supervisor.init([], strategy: :one_for_one)
  end
end
