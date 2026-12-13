defmodule Cadence.Data.Dispatch.Handler do
  @moduledoc """
  Behaviour for packet-level application handlers.
  """

  alias Cadence.Data.Dispatch.Contracts.WorkItem
  alias Cadence.Data.Protocol.Contracts.PacketRecord

  @callback handler_key() :: atom()
  @callback handle(PacketRecord.t(), WorkItem.t()) :: {:ok, [term()]} | {:error, term()}
end
