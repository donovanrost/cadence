defmodule Cadence.MissionRuntime.Engine.Sinks do
  @moduledoc """
  The engine's side of `Cadence.MissionRuntime.Engine.Contracts.OutputSink`: it runs the registered sinks
  over a batch, in plug-in order, and knows no sink by name.

  A sink set is `[{sink_module, state}]`, built once when the runtime is composed (`init_all/1`)
  and carried in the persistence policy (`:sinks`).
  """

  alias Cadence.MissionRuntime.Engine.Contracts.OutputSink

  @type t :: [{module(), OutputSink.state()}]

  @doc "The sinks of the composed plug-ins, each initialised with its plug-in's policy."
  @spec init_all([{module(), map()}]) :: t()
  def init_all(plugins) when is_list(plugins) do
    Enum.flat_map(plugins, fn {plugin, policy} ->
      sinks = if function_exported?(plugin, :output_sinks, 0), do: plugin.output_sinks(), else: []

      Enum.map(sinks, fn sink ->
        {:module, ^sink} = Code.ensure_loaded(sink)
        {sink, sink.init(policy)}
      end)
    end)
  end

  @doc """
  Tells every sink that implements `partition_started/2` that a partition owner has begun to run.
  """
  @spec partition_started(t(), map()) :: :ok
  def partition_started(sinks, ctx) when is_list(sinks) do
    Enum.each(sinks, fn {sink, state} ->
      if function_exported?(sink, :partition_started, 2),
        do: :ok = sink.partition_started(state, ctx)
    end)
  end

  @doc """
  The active alarm states a recovering partition seeds from: the answer of the first sink that
  implements `recovered_monitoring_states/4`, `[]` when none does.
  """
  @spec recovered_monitoring_states(t(), String.t(), [String.t()], [String.t()]) :: [tuple()]
  def recovered_monitoring_states(sinks, mission_id, policy_ids, effective_states)
      when is_list(sinks) do
    Enum.find_value(sinks, [], fn {sink, state} ->
      if function_exported?(sink, :recovered_monitoring_states, 4),
        do: sink.recovered_monitoring_states(state, mission_id, policy_ids, effective_states)
    end)
  end

  @doc "The state a sink was initialised with, or nil when it is not in the set."
  @spec state(t(), module()) :: OutputSink.state() | nil
  def state(sinks, sink) when is_list(sinks) do
    Enum.find_value(sinks, fn
      {^sink, state} -> {:ok, state}
      _other -> nil
    end)
    |> case do
      {:ok, state} -> state
      nil -> nil
    end
  end

  @doc "Whether some sink consumes the engine output."
  @spec accepts?(t(), term()) :: boolean()
  def accepts?(sinks, output) when is_list(sinks) do
    Enum.any?(sinks, fn {sink, _state} ->
      function_exported?(sink, :accepts?, 1) and sink.accepts?(output)
    end)
  end

  @doc """
  What the sinks derive for a result when the engine builds it: each sink's `annotate/1`, merged.
  """
  @spec annotate_all(t(), map()) :: map()
  def annotate_all(sinks, ctx) when is_list(sinks) do
    Enum.reduce(sinks, %{}, fn {sink, _state}, acc ->
      if function_exported?(sink, :annotate, 1), do: Map.merge(acc, sink.annotate(ctx)), else: acc
    end)
  end

  @doc """
  Persists a batch: every sink's `persist/4` in order, each handed what the ones before returned,
  then every sink's `publish/3` in the same order. The first error stops the batch and nothing is
  published.
  """
  @spec persist_all(t(), [map()], keyword()) :: :ok | {:error, term()}
  def persist_all(sinks, prepared_results, opts) when is_list(sinks) and is_list(opts) do
    sinks
    |> Enum.reduce_while({:ok, %{}}, fn {sink, state}, {:ok, persisted} ->
      case sink.persist(state, prepared_results, opts, persisted) do
        {:ok, persisted} -> {:cont, {:ok, persisted}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, persisted} -> publish_all(sinks, opts, persisted)
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  Completes a batch that one sink has already written outside the engine (a caller with no
  runtime, for instance a history store's write): the sinks after `written_by` persist over what
  it returned in `persisted` (with no prepared results of their own), then every sink publishes, in
  plug-in order, exactly as `persist_all/3` does after the first sink. The first error stops the
  batch and nothing is published.
  """
  @spec persist_after(t(), module(), map(), keyword()) :: :ok | {:error, term()}
  def persist_after(sinks, written_by, persisted, opts)
      when is_list(sinks) and is_atom(written_by) and is_map(persisted) and is_list(opts) do
    sinks
    |> Enum.drop_while(fn {sink, _state} -> sink != written_by end)
    |> Enum.drop(1)
    |> Enum.reduce_while({:ok, persisted}, fn {sink, state}, {:ok, persisted} ->
      case sink.persist(state, [], opts, persisted) do
        {:ok, persisted} -> {:cont, {:ok, persisted}}
        {:error, reason} -> {:halt, {:error, reason}}
      end
    end)
    |> case do
      {:ok, persisted} -> publish_all(sinks, opts, persisted)
      {:error, reason} -> {:error, reason}
    end
  end

  defp publish_all(sinks, opts, persisted) do
    Enum.each(sinks, fn {sink, state} ->
      if function_exported?(sink, :publish, 3), do: :ok = sink.publish(state, opts, persisted)
    end)
  end

  @doc "Whether some sink makes outputs visible on the ingress hot path."
  @spec hot_path?(t()) :: boolean()
  def hot_path?(sinks) when is_list(sinks) do
    Enum.any?(sinks, fn {sink, state} ->
      function_exported?(sink, :hot_path?, 1) and sink.hot_path?(state)
    end)
  end

  @doc "Records the outputs with every sink that runs on the hot path; the first error stops."
  @spec record_hot_path(t(), map(), [term()]) :: :ok | {:error, term()}
  def record_hot_path(sinks, ctx, outputs) when is_list(sinks) do
    Enum.reduce_while(sinks, :ok, fn {sink, state}, :ok ->
      with true <- function_exported?(sink, :hot_path?, 1) and sink.hot_path?(state),
           {:error, reason} <- sink.record_hot_path(state, ctx, outputs) do
        {:halt, {:error, reason}}
      else
        _ok_or_skipped -> {:cont, :ok}
      end
    end)
  end
end
