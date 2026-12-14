defmodule Cadence.Management.Governance.BindingSetMemberRow do
  @moduledoc """
  One endpoint of a membership-form binding-set version, pointing at its template artifact (#447).
  Written and read by `BindingSetStorage` in set-based statements; a trigger makes them insert-only.
  """

  use Ecto.Schema

  @schema_prefix "management"
  schema "governed_binding_set_members" do
    field(:binding_set_row_id, :integer)
    field(:organization_id, :string)
    field(:mission_id, :string)
    field(:artifact_sha256, :string)
    field(:source_endpoint_ref, :string)
    field(:inserted_at, :naive_datetime)
  end
end
