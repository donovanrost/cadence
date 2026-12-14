defmodule Cadence.Boundary.Modules do
  @moduledoc """
  Probes for optional callbacks on modules named by configuration, a registry or a struct field.

  `function_exported?/3` is false for a module the VM has not loaded yet (code loads lazily), so a
  bare probe answers "not exported" for an adapter nobody has called yet: a race that depends on
  what ran first. `exports?/3` loads the module, then probes.
  """

  @doc "Whether `module` can be loaded and exports `function/arity`."
  @spec exports?(module(), atom(), non_neg_integer()) :: boolean()
  def exports?(module, function, arity) when is_atom(module) do
    Code.ensure_loaded?(module) and function_exported?(module, function, arity)
  end
end
