defmodule Cadence.RuntimeCase do
  use ExUnit.CaseTemplate

  @moduledoc """
  Tests that run the mission runtime of a layer. The application under test is started by `mix test`.

  The case owns the sandbox in shared mode and, around each test, stops the missions the test
  started. What "the missions" are depends on the layer: the default `support:` is
  `Cadence.RuntimeTestSupport` (Data's runtime); a Control test passes
  `support: Cadence.RunningMissionsTestSupport`, which stops Control's missions and settlers as well.
  A case that needs two layers lives in the higher one and `use`s the lower (S0 design 7.2).

  `isolated: true` tags the test `runtime_case: :isolated`: it gets its own, non-shared sandbox
  owner and no runtime preparation.
  """

  using opts do
    isolated? = Keyword.get(opts, :isolated, false)
    support = Keyword.get(opts, :support, Cadence.RuntimeTestSupport)

    quote do
      @moduletag :runtime
      @moduletag runtime_support: unquote(support)

      if unquote(isolated?) do
        @moduletag runtime_case: :isolated
      end

      alias Cadence.Platform.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Cadence.DataCase
    end
  end

  setup tags do
    setup_owned_runtime(tags)
  end

  def setup_owned_runtime(%{runtime_case: :isolated} = tags) do
    pid = Cadence.DataCase.start_sandbox_owner!(tags, shared?: false)

    on_exit(fn ->
      stop_isolated_sandbox_owner(pid)
    end)

    %{sandbox_owner_pid: pid}
  end

  def setup_owned_runtime(tags) do
    support = Map.get(tags, :runtime_support, Cadence.RuntimeTestSupport)
    support.prepare_default_runtime()

    pid = Cadence.DataCase.start_sandbox_owner!(tags, shared?: true)

    on_exit(fn ->
      support.cleanup_default_runtime()
      Cadence.DataCase.stop_sandbox_owner(pid)
      Cadence.DataCase.ensure_started!()
    end)

    :ok
  end

  defp stop_isolated_sandbox_owner(pid) do
    if Process.alive?(pid) do
      Cadence.DataCase.stop_sandbox_owner(pid)
    end

    :ok
  catch
    :exit, _reason -> :ok
  end
end
