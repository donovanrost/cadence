defmodule Cadence.Platform.RunMemo do
  @moduledoc """
  A memo for what one change-set run (a stage, a preview, an apply) reads again and again: the
  same catalog revision or composition judged for every craft that names it. Inside `with_memo/1`
  `fetch/2` computes a key once; outside it, `fetch/2` just computes.

  Only reads of state the run's own writes never change belong here (catalogs, compositions), so
  the memo ends with the run and is never shared between processes.
  """

  @key {__MODULE__, :memo}

  @doc "Runs `fun` with a fresh memo, unless one is already open (the outer run's memo serves)."
  @spec with_memo((-> result)) :: result when result: term()
  def with_memo(fun) when is_function(fun, 0) do
    case Process.get(@key) do
      nil ->
        Process.put(@key, %{})

        try do
          fun.()
        after
          Process.delete(@key)
        end

      _open ->
        fun.()
    end
  end

  @doc "The value of `key` in the open memo, computed by `fun` the first time; always `fun` outside one."
  @spec fetch(term(), (-> value)) :: value when value: term()
  def fetch(key, fun) when is_function(fun, 0) do
    case Process.get(@key) do
      %{^key => value} ->
        value

      %{} = memo ->
        value = fun.()
        Process.put(@key, Map.put(memo, key, value))
        value

      nil ->
        fun.()
    end
  end
end
