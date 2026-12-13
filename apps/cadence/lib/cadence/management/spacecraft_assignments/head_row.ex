defmodule Cadence.Management.SpacecraftAssignments.HeadRow do
  @moduledoc """
  The head of a spacecraft's configuration history: the revision `SpacecraftAssignments` resolves
  for it.
  """

  use Ecto.Schema

  @primary_key false

  @schema_prefix "management"
  schema "spacecraft_configuration_heads" do
    field(:organization_id, :string, primary_key: true)
    field(:mission_id, :string, primary_key: true)
    field(:spacecraft_id, :string, primary_key: true)
    field(:configuration_revision_id, :string)
  end
end
