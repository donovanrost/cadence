defmodule Cadence.Commanding.Uplink do
  @moduledoc """
  The command encoder's surface: encodes a compiled command definition into the exact bytes of
  one command. The runtime half (session admission, transmission, prepared sends) is
  `Cadence.Commanding.Uplink.Runtime.Transmission`.
  """

  alias Cadence.Commanding.Uplink.Encoder

  @spec encode(term(), map()) :: {:ok, map()} | {:error, term()}
  def encode(immutable_runtime_definition, resolved_argument_values)
      when is_map(resolved_argument_values) do
    Encoder.encode(immutable_runtime_definition, resolved_argument_values)
  end
end
