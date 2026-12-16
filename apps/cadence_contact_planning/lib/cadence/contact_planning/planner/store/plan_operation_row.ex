defmodule Cadence.ContactPlanning.Planner.Store.PlanOperationRow do
  @moduledoc false

  use Ecto.Schema

  @primary_key {:contact_plan_operation_id, :string, autogenerate: false}
  @schema_prefix "contact_planning"
  schema "contact_plan_operations" do
    field(:organization_id, :string)
    field(:mission_id, :string)
    field(:operation_id, :string)
    field(:contact_plan_id, :string)
    field(:action, :string)
    field(:actor_id, :string)
    field(:request_sha256, :string)
    field(:response_status, :integer)
    field(:response_document, :map)
    field(:inserted_at, :utc_datetime_usec)
  end
end
