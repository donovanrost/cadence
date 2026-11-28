defmodule Cadence.Repo.Migrations.AllowClosedContactPlanBookingWindows do
  use Ecto.Migration

  @execution_states "'pending', 'requesting', 'reserved', 'uncertain', 'rejected', 'failed'"
  @plan_states "'draft', 'pending_approval', 'approved', 'executing', 'partially_reserved', 'reserved', 'failed', 'canceled', 'superseded'"

  def up do
    replace_constraint(
      :contact_plan_execution_items,
      :contact_plan_execution_items_state_check,
      @execution_states <> ", 'skipped'"
    )

    replace_constraint(
      :contact_plans,
      :contact_plans_state_check,
      @plan_states <> ", 'windows_closed'"
    )
  end

  def down do
    replace_constraint(:contact_plans, :contact_plans_state_check, @plan_states)

    replace_constraint(
      :contact_plan_execution_items,
      :contact_plan_execution_items_state_check,
      @execution_states
    )
  end

  defp replace_constraint(table, name, states) do
    drop(constraint(table, name))
    create(constraint(table, name, check: "lifecycle_state IN (#{states})"))
  end
end
