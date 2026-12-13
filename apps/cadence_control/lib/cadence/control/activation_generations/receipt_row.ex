defmodule Cadence.Control.ActivationGenerations.ReceiptRow do
  @moduledoc """
  The receipt that a mission generation was applied: one row per (mission, generation), written
  by `Receipts` in one statement with the activation that applied it.
  """

  use Ecto.Schema

  @primary_key false

  @schema_prefix "control"
  schema "mission_generation_receipts" do
    field(:organization_id, :string, primary_key: true)
    field(:mission_id, :string, primary_key: true)
    field(:generation, :integer, primary_key: true)
    field(:activation_id, :string)
    field(:binding_set_id, :string)
    field(:binding_set_version, :integer)
    field(:applied_at, :naive_datetime)
  end
end
