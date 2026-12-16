defmodule Cadence.TestSupport.LayerJobRunner do
  @moduledoc """
  A `Cadence.Platform.Jobs.Runner` over one layer's declared job handlers, for a test that runs a
  durable job in-process. The root merges every layer's handlers (`Cadence.RootComposition.job_handlers/0`);
  a layer's test runs the jobs its layer owns and so needs only that layer's key, never the root.

  The keys are `config :cadence_models, :job_handlers`, `config :cadence_telemetry, :job_handlers`
  and `config :cadence_workspace, :job_handlers`.
  It reads configuration only and names no layer's module, so it lives in Platform's test support;
  every app above uses it through the dependency. Tests that check the merge itself belong to the
  root.
  """

  alias Cadence.Platform.Jobs.Runner

  @spec for_layer(:models | :telemetry | :workspace) :: Runner.t()
  def for_layer(:models),
    do: Runner.new(Application.get_env(:cadence_models, :job_handlers, %{}))

  def for_layer(:telemetry),
    do: Runner.new(Application.get_env(:cadence_telemetry, :job_handlers, %{}))

  def for_layer(:workspace),
    do: Runner.new(Application.get_env(:cadence_workspace, :job_handlers, %{}))
end
