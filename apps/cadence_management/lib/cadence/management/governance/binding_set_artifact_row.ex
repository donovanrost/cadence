defmodule Cadence.Management.Governance.BindingSetArtifactRow do
  @moduledoc """
  One membership-form binding-set template, stored once per content hash (#447). Rows are written
  and read by `BindingSetStorage` in set-based statements; a trigger makes them insert-only.
  """

  use Ecto.Schema

  @primary_key false

  @schema_prefix "management"
  schema "governed_binding_artifacts" do
    field(:organization_id, :string, primary_key: true)
    field(:mission_id, :string, primary_key: true)
    field(:artifact_sha256, :string, primary_key: true)
    field(:template, :map)
    field(:inserted_at, :naive_datetime)
  end
end
