defmodule Cadence.MissionRuntime.Engine.PartitionStreamKeyRow do
  @moduledoc """
  One allocated stream ordinal of a runtime partition (`PartitionStreamKeys`): kept for good, so a
  replay of the same stream gets the same ordinal.
  """

  use Ecto.Schema

  @primary_key {:ordinal, :id, []}

  @schema_prefix "mission_runtime"
  schema "partition_stream_keys" do
    field(:mission_id, :string)
    field(:partition_id, :string)
    field(:stream_key, :string)
    field(:inserted_at, :naive_datetime)
  end
end
