defmodule Cadence.Test.AlternateRegisteredSemanticAlgorithm do
  @moduledoc false
  @behaviour Cadence.Semantics.RegisteredImplementation

  @impl true
  def evaluate(inputs, state, _context), do: {:ok, inputs, state}
end
