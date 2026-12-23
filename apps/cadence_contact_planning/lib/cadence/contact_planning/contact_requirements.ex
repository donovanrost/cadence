defmodule Cadence.ContactPlanning.ContactRequirements do
  @moduledoc """
  What operators want contacted and when: contact requirements and the recurring templates that
  generate them, with their versions, schedules, supersession, and the inputs of a reviewed fleet
  start. Management's authored intent; planners in control read it, they do not write it.

  This is the feature's surface for other layers. The console's authoring workflows (requirements
  and templates) are the functions below, each the existing workflow function under a use-case name.
  Everything else in the feature is internal.
  """

  alias Cadence.ContactPlanning.ContactRequirements.{
    ContactRequirements,
    ContactRequirementTemplates,
    FleetStartInputs,
    FleetStartMaterialization,
    FleetStartProjection,
    PlanningRequirements,
    PlanningTemplates,
    TemplateDayReview,
    TemplateSupersession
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

  # The reviewed manual fleet start (`Planner.FleetPlanningStarts`) composes these
  # in one control transaction: the exact inputs, the template materialization, the supersession
  # of what the new fan-out replaces, and the review shown to the operator.

  @doc "The most requirements one fleet run may pin."
  def fleet_run_requirement_limit, do: FleetStartInputs.maximum_requirements()

  def fleet_start_inputs(scope, mission_id, window),
    do: FleetStartInputs.load(scope, mission_id, window)

  def fleet_start_inputs(scope, mission_id, window, locked),
    do: FleetStartInputs.load(scope, mission_id, window, locked)

  def fleet_start_inputs(scope, mission_id, window, locked, as_of),
    do: FleetStartInputs.load(scope, mission_id, window, locked, as_of)

  def fleet_start_estimate(organization_id, mission_id, window),
    do: FleetStartInputs.estimate(organization_id, mission_id, window)

  def fleet_start_estimate(organization_id, mission_id, window, as_of),
    do: FleetStartInputs.estimate(organization_id, mission_id, window, as_of)

  def materialize_template(scope, mission_id, template),
    do: FleetStartMaterialization.materialize(scope, mission_id, template)

  def prepare_template_supersession(organization_id, mission_id, templates, as_of),
    do: TemplateSupersession.prepare(organization_id, mission_id, templates, as_of)

  def cancel_prepared_template_supersession(scope, mission_id, candidates, as_of),
    do: TemplateSupersession.cancel_prepared(scope, mission_id, candidates, as_of)

  def fleet_start_review(inputs, pages), do: FleetStartProjection.review(inputs, pages)

  def fleet_start_policy(policy_version), do: FleetStartProjection.policy(policy_version)

  @doc "The scheduled planner's template fan-out for a horizon (`ContactRequirementTemplates.materialize_active/5`)."
  def materialize_active_templates(scope, mission_id, from, until),
    do: ContactRequirementTemplates.materialize_active(scope, mission_id, from, until)

  def materialize_active_templates(scope, mission_id, from, until, opts),
    do: ContactRequirementTemplates.materialize_active(scope, mission_id, from, until, opts)

  # Reads of the requirement and template stores that a write path here also uses.

  def fetch_requirement(organization_id, mission_id, requirement_id),
    do: ContactRequirements.fetch(organization_id, mission_id, requirement_id)

  def fetch_requirement_version(organization_id, mission_id, requirement_id, version),
    do: ContactRequirements.fetch_version(organization_id, mission_id, requirement_id, version)

  def list_current_requirements(organization_id, mission_id),
    do: ContactRequirements.list(organization_id, mission_id)

  def list_current_requirements(organization_id, mission_id, opts),
    do: ContactRequirements.list(organization_id, mission_id, opts)

  def count_current_requirements(organization_id, mission_id, opts),
    do: ContactRequirements.count(organization_id, mission_id, opts)

  def count_requirement_templates(organization_id, mission_id, opts),
    do: ContactRequirementTemplates.count(organization_id, mission_id, opts)

  def list_requirement_templates(organization_id, mission_id),
    do: ContactRequirementTemplates.list(organization_id, mission_id)

  def list_requirement_templates(organization_id, mission_id, opts),
    do: ContactRequirementTemplates.list(organization_id, mission_id, opts)

  def preview_template_occurrences(version, from, until),
    do: ContactRequirementTemplates.preview_occurrences(version, from, until)

  def preview_template_occurrences(version, from, until, now),
    do: ContactRequirementTemplates.preview_occurrences(version, from, until, now)
end
