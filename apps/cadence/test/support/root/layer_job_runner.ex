# planes:home root
defmodule Cadence.TestSupport.LayerJobRunner do
  @moduledoc """
  A `Cadence.Platform.Jobs.Runner` over one layer's declared job handlers, for a test that runs a
  durable job in-process. The root merges every layer's handlers (`Cadence.RootComposition.job_handlers/0`);
  a layer's test runs the jobs its layer owns and so needs only that layer's key, never the root.

  The keys are `config :cadence_management, :job_handlers`, `config :cadence_data, :job_handlers`,
  `:control_job_handlers` and `:reads_job_handlers` (CP, AD). Tests that check the merge itself
  belong to the root.
  """

  alias Cadence.Platform.Jobs.Runner

  @spec for_layer(:management | :data | :control | :reads) :: Runner.t()
  def for_layer(:management),
    do: Runner.new(Application.get_env(:cadence_management, :job_handlers, %{}))

  def for_layer(:data), do: Runner.new(Application.get_env(:cadence_data, :job_handlers, %{}))

  def for_layer(layer) when layer in [:control, :reads] do
    Runner.new(Application.get_env(:cadence, :"#{layer}_job_handlers", %{}))
  end
end
