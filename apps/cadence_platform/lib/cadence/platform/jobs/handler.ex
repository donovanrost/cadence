defmodule Cadence.Platform.Jobs.Handler do
  @moduledoc """
  A durable job's executor. The queue is Platform-owned and names no domain module; the
  composition lists `{module, function}` handlers per job type (each layer declares its own under
  `config :cadence_<layer>, :job_handlers`, and the root merges them), and
  `Cadence.Platform.Jobs.Runner` calls them with the job's id. The function is usually `execute_enqueued_run/1`; a few jobs name
  another (`execute_enqueued_refresh_run/1`) with the same shape.
  """

  @callback execute_enqueued_run(String.t()) :: {:ok, term()} | {:error, term()}
end
