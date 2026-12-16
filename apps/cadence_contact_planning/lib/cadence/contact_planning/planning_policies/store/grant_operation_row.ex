defmodule Cadence.ContactPlanning.PlanningPolicies.Store.GrantOperationRow do
  @moduledoc false

  use Ecto.Schema

  @primary_key {:automation_grant_operation_id, :string, autogenerate: false}
  @schema_prefix "contact_planning"
  schema "automation_grant_operations" do
    field(:organization_id, :string)
    field(:mission_id, :string)
    field(:operation_id, :string)
    field(:automation_grant_id, :string)
    field(:action, :string)
    field(:actor_id, :string)
    field(:request_sha256, :string)
    field(:response_status, :integer)
    field(:response_document, :map)
    field(:inserted_at, :utc_datetime_usec)
  end
end
