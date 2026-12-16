defmodule Cadence.Telemetry.Semantics.LivePolicyRow do
  @moduledoc """
  The live semantic policies and groups of a mission's current generation, written in the same
  transaction as the generation's observations (`Observations`).
  """

  use Ecto.Schema

  @primary_key false

  @schema_prefix "telemetry"
  schema "semantic_live_policies" do
    field(:organization_id, :string, primary_key: true)
    field(:mission_id, :string, primary_key: true)
    field(:generation, :integer)
    field(:policy_ids, {:array, :string})
    field(:groups, :map)
    field(:inserted_at, :naive_datetime)
    field(:updated_at, :naive_datetime)
  end
end
