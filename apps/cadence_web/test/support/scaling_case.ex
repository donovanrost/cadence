defmodule CadenceWeb.ScalingCase do
  @moduledoc """
  A scaling module builds its two worlds once and runs every endpoint against them.

  `setup_all` starts one **shared** sandbox owner for the whole module, so what `setup_all`
  persists (both worlds, in the owner's single transaction) is visible to every test, and to
  channel processes and Tasks, without allowances. The owner is stopped (and everything rolled
  back) after the module's last test. This is why a scaling module is `async: false`: shared mode
  is one global connection owner. Tests may write (create a group, decide it) because nothing is
  asserted about the shared rows beyond the endpoint's own cost, and every measured run makes its own.

  The ConnCase per-test sandbox is not used: it would replace the shared owner.
  """

  use ExUnit.CaseTemplate

  alias Cadence.Platform.Auth.MissionOrganizationCache
  alias Ecto.Adapters.SQL.Sandbox

  using do
    quote do
      @endpoint CadenceWeb.Endpoint

      import Plug.Conn
      import Phoenix.ConnTest
      alias CadenceWeb.Scaling
    end
  end

  setup_all do
    MissionOrganizationCache.reset()
    owner = Sandbox.start_owner!(Cadence.Platform.Repo, shared: true, ownership_timeout: 600_000)
    on_exit(fn -> Sandbox.stop_owner(owner) end)
    :ok
  end
end
