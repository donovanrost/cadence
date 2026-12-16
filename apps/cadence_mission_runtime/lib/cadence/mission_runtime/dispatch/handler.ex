defmodule Cadence.MissionRuntime.Dispatch.Handler do
  @moduledoc """
  Behaviour for packet-level application handlers.
  """

  alias Cadence.MissionRuntime.Dispatch.Contracts.WorkItem
  alias Cadence.MissionRuntime.Protocol.Contracts.PacketRecord

  @callback handler_key() :: atom()
  @callback handle(PacketRecord.t(), WorkItem.t()) :: {:ok, [term()]} | {:error, term()}
end
