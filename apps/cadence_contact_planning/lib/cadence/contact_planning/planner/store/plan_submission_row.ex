defmodule Cadence.ContactPlanning.Planner.Store.PlanSubmissionRow do
  @moduledoc false

  use Ecto.Schema

  @primary_key {:contact_plan_submission_id, :string, autogenerate: false}
  @schema_prefix "contact_planning"
  schema "contact_plan_submissions" do
    field(:organization_id, :string)
    field(:mission_id, :string)
    field(:contact_plan_id, :string)
    field(:contact_plan_version, :integer)
    field(:round, :integer)
    field(:actor_document, :map)
    field(:note, :string)
    field(:unchanged, :boolean, default: false)
    field(:acknowledgements_document, {:array, :map}, default: [])
    # The approval policy in force at submit (M2). Since #257 a submit never approves; the
    # approval is its own decision, which records the policy it was made under.
    field(:policy_document, :map)
    field(:submitted_at, :utc_datetime_usec)
  end
end
