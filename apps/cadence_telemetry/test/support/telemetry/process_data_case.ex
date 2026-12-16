defmodule Cadence.ProcessDataCase do
  @moduledoc """
  Tests that hold process data (shared sandbox, no async). Cleanup stops the runtime's missions: a
  Control test passes `support: Cadence.RunningMissionsTestSupport` (see `Cadence.RuntimeCase`).
  """

  use ExUnit.CaseTemplate

  using opts do
    if Keyword.get(opts, :async, false) do
      raise ArgumentError, "Cadence.ProcessDataCase does not support async tests"
    end

    support = Keyword.get(opts, :support, Cadence.RuntimeTestSupport)

    quote do
      @moduletag :data
      @moduletag :process_data
      @moduletag runtime_support: unquote(support)

      alias Cadence.Platform.Repo

      import Ecto
      import Ecto.Changeset
      import Ecto.Query
      import Cadence.DataCase
    end
  end

  setup tags do
    if tags[:async] do
      raise ArgumentError, "Cadence.ProcessDataCase does not support async tests"
    end

    owner = Cadence.DataCase.start_sandbox_owner!(tags, shared?: true)

    on_exit(fn ->
      Map.get(tags, :runtime_support, Cadence.RuntimeTestSupport).cleanup_default_runtime()
      Cadence.DataCase.stop_sandbox_owner(owner)
    end)

    :ok
  end
end
