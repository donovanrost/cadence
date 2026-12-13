defmodule Cadence.Data.TelemetryQuery do
  @moduledoc """
  Backend-agnostic telemetry series query over the history and current-value stores.

  The caller resolves everything that needs dashboard or mission meaning (clock, window,
  sampling, scope, source binding, credentials) and passes plain values:

    * `run/2` takes a `Contracts.Query` and a `Contracts.Target` and returns a `Contracts.Result`
      per point: latest samples, bounded history, native decimation buckets or watermarks. It makes
      one store call per point, plus one batch read of observation identity states for latest and
      history. It halts at the first point whose store call fails.
    * `inspect_sample/2` looks one exact physical sample up through the captured history policy.

  Data owns no process, timeout or circuit breaker here: the caller wraps these calls in its own.
  A second time-series backend is a `Cadence.Data.Telemetry.HistoryStore` implementation; `Query`
  and `Result` do not change.
  """

  alias Cadence.Data.Telemetry.Contracts.Sample
  alias Cadence.Data.TelemetryQuery.Contracts.{Query, Result, SampleQuery, Target}
  alias Cadence.Data.TelemetryQuery.Execution

  @doc "Runs a series query against a resolved target."
  @spec run(Query.t(), Target.t()) :: {:ok, Result.t()} | {:error, Result.failure()}
  def run(%Query{} = query, %Target{} = target), do: Execution.run(query, target)

  @doc "Looks one exact physical sample up through the target's captured history policy."
  @spec inspect_sample(SampleQuery.t(), Target.t()) ::
          {:ok, %{organization_id: binary(), sample: Sample.t()}}
          | {:error, term()}
  def inspect_sample(%SampleQuery{} = query, %Target{} = target),
    do: Execution.inspect_sample(query, target)
end
