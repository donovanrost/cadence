defmodule Cadence.Fleet.BindingSetHash do
  @moduledoc """
  The content hash of a binding set, computed once for each distinct set a request holds
  (QA-14501).

  A review or an approval reads, plans, checks and records the same set in several steps, and each
  step recomputed the hash of thousands of instances (0.3 to 0.6 s at 500 craft, six times in a
  review). Inside `scoped/1` a set exactly equal (`===`) to one already hashed in the call returns
  that hash; any other set is hashed by `BindingSet.content_sha256/1`.

  The hash is a pure function of the set, so this recognises a repeat and never skips the
  computation of a set it has not seen in the call: every build, approve, admit and run still
  recomputes with today's code and fails closed (DEC-R2-1). Nothing outlives `scoped/1`: the
  process holds no set after it returns, and a later call computes with whatever code is then
  loaded. Calls nest; only the outermost clears. A process outside `scoped/1` computes every time.
  """

  alias Cadence.Capability.Dispatch.BindingSet

  # A request holds the active set and the next one; a third is room for a read-back.
  @remembered 3
  @memo {__MODULE__, :memo}

  @doc "The hash of `binding_set`: remembered inside `scoped/1`, computed outside it."
  @spec content_sha256(BindingSet.t()) :: binary()
  def content_sha256(%BindingSet{} = binding_set) do
    case Process.get(@memo) do
      nil -> BindingSet.content_sha256(binding_set)
      known -> remembered(known, binding_set)
    end
  end

  @doc "Runs `fun`; the hashes it asks for of one set are computed once."
  @spec scoped((-> result)) :: result when result: term()
  def scoped(fun) when is_function(fun, 0) do
    if Process.get(@memo) do
      fun.()
    else
      Process.put(@memo, [])

      try do
        fun.()
      after
        Process.delete(@memo)
      end
    end
  end

  defp remembered(known, binding_set) do
    case Enum.find(known, fn {set, _sha} -> set === binding_set end) do
      {_set, sha} ->
        sha

      nil ->
        sha = BindingSet.content_sha256(binding_set)
        Process.put(@memo, Enum.take([{binding_set, sha} | known], @remembered))
        sha
    end
  end
end
