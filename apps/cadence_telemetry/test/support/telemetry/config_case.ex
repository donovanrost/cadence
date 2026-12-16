defmodule Cadence.ConfigCase do
  @moduledoc """
  Tests of configuration that may also run the mission runtime (`@moduletag :runtime`). Like
  `Cadence.RuntimeCase`, a Control test passes `support: Cadence.RunningMissionsTestSupport`.
  """

  use ExUnit.CaseTemplate

  using opts do
    support = Keyword.get(opts, :support, Cadence.RuntimeTestSupport)

    quote do
      @moduletag :config
      @moduletag runtime_support: unquote(support)

      alias Cadence.Platform.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Cadence.DataCase
    end
  end

  setup tags do
    if tags[:runtime] do
      Cadence.RuntimeCase.setup_owned_runtime(tags)
    else
      setup_owned_config(tags)
    end
  end

  defp setup_owned_config(tags) do
    Cadence.DataCase.ensure_started!()

    pid = Cadence.DataCase.start_sandbox_owner!(tags, shared?: true)

    on_exit(fn ->
      Cadence.DataCase.stop_sandbox_owner(pid)
      Cadence.DataCase.ensure_started!()
    end)

    :ok
  end
end
