defmodule Cadence.TestSupport.TelemetryStub do
  @moduledoc """
  Source options that put test functions behind the telemetry stores.

  `Cadence.Data.TelemetryQuery` reads through the captured store policies, so a test injects data
  by handing the telemetry source a stub `HistoryStore` and `CurrentValueStore` backend:

      source_opts: %{telemetry: TelemetryStub.source_opts(latest_fun: latest, watermark_fun: wm)}

  The functions are `(organization_id, mission_id, point_id, opts)`, where `opts` are the store
  options the query compiled. Keys: `:latest_fun` (current value, or the as-of history read),
  `:history_fun`, `:decimated_history_fun`, `:watermark_fun`. A read without a function goes to
  the configured store. A `:history_store_policy` given here answers exact physical sample
  lookups (`fetch_sample`). Every other key passes through unchanged.
  """

  alias Cadence.Data.Telemetry.{CurrentValueStore, HistoryStore}
  alias Cadence.TestSupport.{StubCurrentValueStore, StubHistoryStore}

  @funs [
    latest_fun: :latest,
    history_fun: :history,
    decimated_history_fun: :decimated,
    watermark_fun: :watermark
  ]

  @spec source_opts(keyword()) :: keyword()
  def source_opts(opts) when is_list(opts) do
    {physical, opts} = Keyword.pop(opts, :history_store_policy)
    {funs, rest} = Keyword.split(opts, Keyword.keys(@funs))

    funs =
      for {key, fun} <- funs, not is_nil(fun), do: {Keyword.fetch!(@funs, key), fun}

    funs = if physical, do: [{:physical, physical} | funs], else: funs

    rest
    |> Keyword.put(:history_store_policy, HistoryStore.policy([module: StubHistoryStore] ++ funs))
    |> Keyword.put(
      :current_value_store_policy,
      CurrentValueStore.policy([module: StubCurrentValueStore] ++ funs)
    )
  end
end
