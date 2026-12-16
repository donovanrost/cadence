defmodule Cadence.TestSupport.StubHistoryStore do
  @moduledoc """
  A `HistoryStore` backend whose reads are test functions, for exercising code that reads
  telemetry history through `Cadence.Telemetry.Query` without a database.

  Build the policy with `Cadence.TestSupport.TelemetryStub`. Each function takes
  `(organization_id, mission_id, point_id, opts)` where `opts` are the store options the query
  compiled (the organization id is passed separately). A read with no function falls through to
  the configured backend.
  """

  @behaviour Cadence.Telemetry.Storage.HistoryStore

  alias Cadence.Telemetry.Storage.HistoryStore

  def child_spec(_opts), do: nil
  def persist_samples(_samples), do: :ok
  def reset, do: :ok

  def sample_history(_mission_id, _point_id, _opts), do: []

  # A latest read as of a bound or a replay is a one-row history read; the query's `latest`
  # function answers it.
  def sample_history(mission_id, point_id, opts, backend_opts) do
    case Keyword.get(backend_opts, :latest) do
      nil ->
        HistoryStore.sample_history(HistoryStore.configured_policy(), mission_id, point_id, opts)

      fun ->
        fun
        |> call(mission_id, point_id, Keyword.drop(opts, [:order, :limit]))
        |> List.wrap()
    end
  end

  def sample_history_result(mission_id, point_id, opts, backend_opts) do
    case Keyword.get(backend_opts, :history) do
      nil ->
        HistoryStore.sample_history_result(
          HistoryStore.configured_policy(),
          mission_id,
          point_id,
          opts
        )

      fun ->
        fun |> call(mission_id, point_id, opts) |> history_result()
    end
  end

  def decimated_sample_history_result(mission_id, point_id, opts, backend_opts) do
    case Keyword.get(backend_opts, :decimated) do
      nil ->
        HistoryStore.decimated_sample_history_result(
          HistoryStore.configured_policy(),
          mission_id,
          point_id,
          opts
        )

      fun ->
        fun |> call(mission_id, point_id, opts) |> decimated_result()
    end
  end

  def sample_watermark_result(mission_id, point_id, opts, backend_opts) do
    case Keyword.get(backend_opts, :watermark) do
      nil ->
        HistoryStore.sample_watermark_result(
          HistoryStore.configured_policy(),
          mission_id,
          point_id,
          opts
        )

      fun ->
        call(fun, mission_id, point_id, opts)
    end
  end

  # Exact physical lookups go to the policy given as `:physical`, when there is one.
  def fetch_sample(query, opts) do
    case Keyword.pop(opts, :physical) do
      {nil, _opts} ->
        {:error, {:unsupported_history_capability, __MODULE__, :fetch_sample}}

      {%{backend: backend, backend_opts: backend_opts}, opts} ->
        backend.fetch_sample(query, Keyword.merge(backend_opts, opts))
    end
  end

  @doc false
  def call(fun, mission_id, point_id, opts) do
    {organization_id, opts} = Keyword.pop(opts, :organization_id)
    fun.(organization_id, mission_id, point_id, opts)
  end

  defp history_result({:ok, %{samples: samples, diagnostics: diagnostics}} = result)
       when is_list(samples) and is_map(diagnostics),
       do: result

  defp history_result(%{samples: samples, diagnostics: diagnostics})
       when is_list(samples) and is_map(diagnostics),
       do: {:ok, %{samples: samples, diagnostics: diagnostics}}

  defp history_result({:error, _reason} = error), do: error

  defp history_result({:ok, samples}) when is_list(samples),
    do: {:ok, %{samples: samples, diagnostics: %{}}}

  defp history_result(samples) when is_list(samples),
    do: {:ok, %{samples: samples, diagnostics: %{}}}

  defp history_result(other), do: other

  defp decimated_result({:ok, %{buckets: buckets, diagnostics: diagnostics}} = result)
       when is_list(buckets) and is_map(diagnostics),
       do: result

  defp decimated_result(%{buckets: buckets, diagnostics: diagnostics})
       when is_list(buckets) and is_map(diagnostics),
       do: {:ok, %{buckets: buckets, diagnostics: diagnostics}}

  defp decimated_result({:error, _reason} = error), do: error
  defp decimated_result({:ok, buckets}) when is_list(buckets), do: {:ok, buckets}
  defp decimated_result(buckets) when is_list(buckets), do: {:ok, buckets}
  defp decimated_result(other), do: other
end
