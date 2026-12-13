defmodule Cadence.Management.ContactRequirements do
  @moduledoc """
  What operators want contacted and when: contact requirements and the recurring templates that
  generate them, with their versions, schedules, supersession, and the inputs of a reviewed fleet
  start. Management's authored intent; planners in control read it, they do not write it.

  This is the feature's surface for other layers. The console's authoring workflows (requirements
  and templates) are the functions below, each the existing workflow function under a use-case name.
  Everything else in the feature is internal.
  """

  alias Cadence.Management.ContactRequirements.{
    PlanningRequirements,
    PlanningTemplates,
    TemplateDayReview
  }

  @doc "The requirement form's fields and defaults."
  def requirement_schema, do: PlanningRequirements.schema()

  def list_requirements(organization_id, mission_id, params),
    do: PlanningRequirements.list(organization_id, mission_id, params)

  def requirements_by_template(organization_id, mission_id, params),
    do: PlanningRequirements.by_template(organization_id, mission_id, params)

  def get_requirement(organization_id, mission_id, requirement_id),
    do: PlanningRequirements.get(organization_id, mission_id, requirement_id)

  def save_requirement(scope, mission_id, requirement_id, params),
    do: PlanningRequirements.save(scope, mission_id, requirement_id, params)

  def end_requirement(scope, mission_id, requirement_id, action, params),
    do: PlanningRequirements.end_requirement(scope, mission_id, requirement_id, action, params)

  def list_templates(organization_id, mission_id),
    do: PlanningTemplates.list(organization_id, mission_id)

  def get_template(organization_id, mission_id, template_id),
    do: PlanningTemplates.get(organization_id, mission_id, template_id)

  def summarize_templates(scope, mission_id), do: PlanningTemplates.summary(scope, mission_id)

  def preview_template(scope, mission_id, params, from, until),
    do: PlanningTemplates.preview(scope, mission_id, params, from, until)

  def save_template(scope, mission_id, template_id, params),
    do: PlanningTemplates.save(scope, mission_id, template_id, params)

  def transition_template(scope, mission_id, template_id, action, params),
    do: PlanningTemplates.transition(scope, mission_id, template_id, action, params)

  def review_template_days(organization_id, mission_id, template_id, now),
    do: TemplateDayReview.review(organization_id, mission_id, template_id, now)
end
