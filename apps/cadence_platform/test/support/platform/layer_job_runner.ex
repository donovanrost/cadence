defmodule Cadence.TestSupport.LayerJobRunner do
  @moduledoc """
  A `Cadence.Platform.Jobs.Runner` over one layer's declared job handlers, for a test that runs a
  durable job in-process. The root merges every layer's handlers (`Cadence.RootComposition.job_handlers/0`);
  a layer's test runs the jobs its layer owns and so needs only that layer's key, never the root.

  The keys are `config :cadence_management, :job_handlers`, `config :cadence_data, :job_handlers`,
  `config :cadence_control, :job_handlers` and `config :cadence_reads, :job_handlers` (CP, AD, AC, AR).
  It reads configuration only and names no layer's module, so it lives in Platform's test support;
  every app above uses it through the dependency. Tests that check the merge itself belong to the
  root.
  """

  alias Cadence.Platform.Jobs.Runner

  @spec for_layer(:management | :data | :control | :reads) :: Runner.t()
  def for_layer(:management),
    do: Runner.new(Application.get_env(:cadence_management, :job_handlers, %{}))

  def for_layer(:data), do: Runner.new(Application.get_env(:cadence_data, :job_handlers, %{}))

  def for_layer(:control),
    do: Runner.new(Application.get_env(:cadence_control, :job_handlers, %{}))

  def for_layer(:reads),
    do: Runner.new(Application.get_env(:cadence_reads, :job_handlers, %{}))
end
