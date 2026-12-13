defmodule Cadence.Management.SpacecraftAssignments.ArtifactRow do
  @moduledoc """
  A spacecraft configuration document stored once per content hash (`SpacecraftAssignments`),
  with the catalog revision and composition it was resolved against.
  """

  use Ecto.Schema

  @primary_key false

  @schema_prefix "management"
  schema "spacecraft_configuration_artifacts" do
    field(:organization_id, :string, primary_key: true)
    field(:mission_id, :string, primary_key: true)
    field(:sha256, :string, primary_key: true)
    field(:document, :map)
    field(:catalog_revision_id, :string)
    field(:composition_id, :string)
    field(:effective_revision_id, :string)
  end
end
