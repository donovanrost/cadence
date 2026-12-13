defmodule Cadence.RuntimeCase do
  use ExUnit.CaseTemplate

  @moduledoc """
  Tests that run the mission runtime. By default the full application is started.

  `layers: [:platform, :data]` names the layers the test needs. Under the per-layer boot suites
  (`mix test.planes`, application not started, `Cadence.BootIsolation.plane_mode?/0`) the case
  starts just those layers; with the application started the option changes nothing. A test that
  passes there with only its own layers proves it needs no others.
  """

  using opts do
    isolated? = Keyword.get(opts, :isolated, false)
    layers = Keyword.get(opts, :layers)

    quote do
      @moduletag :runtime

      if unquote(layers) do
        @moduletag runtime_layers: unquote(layers)
      end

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

  def setup_owned_runtime(%{runtime_layers: layers} = tags) do
    if Cadence.BootIsolation.plane_mode?() do
      setup_layers(layers, tags)
    else
      setup_owned_runtime(Map.delete(tags, :runtime_layers))
    end
  end

  def setup_owned_runtime(%{runtime_case: :isolated} = tags) do
    pid = Cadence.DataCase.start_sandbox_owner!(tags, shared?: false)

    on_exit(fn ->
      stop_isolated_sandbox_owner(pid)
    end)

    %{sandbox_owner_pid: pid}
  end

  def setup_owned_runtime(tags) do
    Cadence.RuntimeTestSupport.prepare_default_runtime()

    pid = Cadence.DataCase.start_sandbox_owner!(tags, shared?: true)

    on_exit(fn ->
      Cadence.RuntimeTestSupport.cleanup_default_runtime()
      Cadence.DataCase.stop_sandbox_owner(pid)
      Cadence.DataCase.ensure_cadence_started!()
    end)

    :ok
  end

  # The application is not started: boot only the layers the test names, then own the sandbox.
  defp setup_layers(layers, tags) do
    Cadence.BootIsolation.boot_dependencies!()
    Cadence.BootIsolation.start_layers!(layers)
    pid = Cadence.DataCase.start_sandbox_owner!(tags, shared?: true)
    on_exit(fn -> stop_isolated_sandbox_owner(pid) end)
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
