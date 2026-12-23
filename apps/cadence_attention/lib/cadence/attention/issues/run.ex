defmodule Cadence.Attention.Issues.Run do
  @moduledoc """
  Reads the registered sources in parallel (R49a).

  `map/3` runs one function per source in its own task, at most `:source_concurrency` at a time
  (default 4: the request must leave the rest of the database pool to others), and gives each source
  its own time, `:source_timeout_ms` (default 3 s) or the source's optional `timeout_ms/0`. A
  source that raises, exits, throws or runs out of time is **degraded**, never fatal: the
  others' answers are returned and the degraded ones are named, so the caller can say the picture
  is partial instead of showing it as complete.

  Every task joins the caller's `Cadence.Platform.ReadMemo` (a read two sources share runs once),
  and `Task` records the caller, so request-cost accounting and sandbox ownership follow the
  work. The result is in registration order whatever order the sources finish in.

  The sources must therefore be safe to run in separate processes; see `Contracts.Source`.
  """

  alias Cadence.Attention.Issues.Contracts.Source
  alias Cadence.Platform.ReadMemo

  require Logger

  @default_concurrency 4
  @default_timeout_ms 3_000

  @type degraded :: %{source: String.t(), reason: :timeout | :failed}
  @type result :: %{results: [{module(), term()}], degraded: [degraded()]}

  @doc """
  `fun.(source)` for every source in `sources`. Returns the `{source, value}` of those that
  answered, in `sources` order, and the `degraded` ones. Options `:concurrency` and `:timeout_ms`
  override the configured values; `:op` names the read in telemetry.
  """
  @spec map([module()], (module() -> term()), keyword()) :: result()
  def map(sources, fun, opts \\ []) when is_function(fun, 1) do
    memo = ReadMemo.handle()
    op = Keyword.get(opts, :op, :issues)
    concurrency = Keyword.get_lazy(opts, :concurrency, &concurrency/0)
    default_timeout = Keyword.get_lazy(opts, :timeout_ms, &timeout_ms/0)

    outcomes =
      sources
      |> Task.async_stream(&read(&1, fun, memo, op, timeout(&1, default_timeout)),
        max_concurrency: concurrency,
        timeout: :infinity,
        ordered: true
      )
      |> Enum.map(fn {:ok, outcome} -> outcome end)

    %{
      results: for({source, {:ok, value}} <- outcomes, do: {source, value}),
      degraded:
        for(
          {source, {:degraded, reason}} <- outcomes,
          do: %{source: source.source(), reason: reason}
        )
    }
  end

  @doc "The configured number of sources read at once."
  @spec concurrency() :: pos_integer()
  def concurrency,
    do: Application.get_env(:cadence_attention, :source_concurrency, @default_concurrency)

  @doc "The configured time a source has to answer, in ms, when it names none of its own."
  @spec timeout_ms() :: pos_integer()
  def timeout_ms,
    do: Application.get_env(:cadence_attention, :source_timeout_ms, @default_timeout_ms)

  defp timeout(source, default),
    do: if(Source.implements?(source, :timeout_ms, 0), do: source.timeout_ms(), else: default)

  # The stream task holds the clock; the read runs in a task of its own so a source that has run
  # out of time can be killed without taking the stream down.
  defp read(source, fun, memo, op, timeout) do
    started = System.monotonic_time()
    task = Task.async(fn -> ReadMemo.adopt(memo, fn -> guarded(source, fun) end) end)

    outcome =
      case Task.yield(task, timeout) || Task.shutdown(task, :brutal_kill) do
        {:ok, {:ok, value}} -> {source, {:ok, value}}
        {:ok, {:failed, kind, reason}} -> failed(source, kind, reason)
        {:exit, reason} -> failed(source, :exit, reason)
        nil -> timed_out(source, timeout)
      end

    emit(source, op, elem(outcome, 1), System.monotonic_time() - started)
    outcome
  end

  defp guarded(source, fun) do
    {:ok, fun.(source)}
  rescue
    exception -> {:failed, :error, Exception.format(:error, exception, __STACKTRACE__)}
  catch
    kind, reason -> {:failed, kind, reason}
  end

  defp failed(source, kind, reason) do
    Logger.warning("attention source #{source.source()} failed (#{kind}): #{inspect(reason)}")
    {source, {:degraded, :failed}}
  end

  defp timed_out(source, timeout) do
    Logger.warning("attention source #{source.source()} gave no answer in #{timeout} ms")
    {source, {:degraded, :timeout}}
  end

  defp emit(source, op, answer, duration) do
    outcome =
      case answer do
        {:ok, _value} -> :ok
        {:degraded, reason} -> reason
      end

    :telemetry.execute(
      [:cadence, :attention, :source, :read],
      %{duration: duration},
      %{source: source.source(), op: op, outcome: outcome}
    )
  end
end
