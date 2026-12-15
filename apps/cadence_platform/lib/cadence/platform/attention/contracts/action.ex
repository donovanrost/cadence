defmodule Cadence.Platform.Attention.Contracts.Action do
  @moduledoc """
  One operator action a source supports, and the input it needs: nothing, a required `:reason`
  (the console's `action_text`), or a `:confirmation` (`confirmed: true`, with an optional note).
  `Cadence.Platform.Attention.act/6` validates the input from this declaration.
  """

  @type name :: :acknowledge | :resolve | :retry
  @type input :: :none | :reason | :confirmation

  @enforce_keys [:name]
  defstruct name: nil, input: :none

  @type t :: %__MODULE__{name: name(), input: input()}
end
