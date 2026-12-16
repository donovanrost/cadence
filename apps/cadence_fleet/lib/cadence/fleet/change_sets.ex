defmodule Cadence.Fleet.ChangeSets do
  @moduledoc """
  A mission's configuration change sets and its configuration revision ledger: staging, preview,
  submission and review, rollback planning, and the read model of both (`docs/apogee/api/domain.md`).

  This is the feature's surface (ADR-025 section 4); the port a plane implements for it is under
  `Cadence.Fleet.ChangeSets.Contracts`. Every function here forwards to the module that owns
  the rows or the rules. Callers authorize first with `Cadence.Fleet.ConfigurationAccess`.
  """

  alias Cadence.Fleet.ChangeSets.{
    ChangeSetStore,
    Editing,
    Kinds,
    Ledger,
    Preview,
    Rollback,
    Staging,
    Status,
    Submission
  }

  @typedoc "The answer of a preview run: verdict, checks, diffs and the optional outcome."
  @type preview :: Preview.t()

  # Change sets

  @doc """
  The spacecraft among `ids` whose runtime framing a profile-framed apply would change, as the
  registered generation builder decides (`Contracts.GenerationBuilder`); none when no builder is
  registered. Ground network's framing hold asks it.
  """
  @spec changed_spacecraft(String.t(), String.t(), [String.t()]) :: [String.t()]
  def changed_spacecraft(organization_id, mission_id, ids) do
    case Application.get_env(:cadence_fleet, :configuration_generation) do
      nil -> []
      builder -> builder.changed_spacecraft(organization_id, mission_id, ids)
    end
  end

  @doc "The mission's open change set in a lane, or nil."
  def active_change_set(mission_id, lane \\ "configuration"),
    do: ChangeSetStore.active(mission_id, lane)

  @doc "A change set of the mission by id."
  def fetch_change_set(mission_id, change_set_id),
    do: ChangeSetStore.fetch(mission_id, change_set_id)

  @doc "The staged operations of a change set."
  def staged_ops(change_set_id), do: ChangeSetStore.staged_ops(change_set_id)

  @doc "Locks a monitoring change set with a settled approval: `{:ok, state}` or `:error`. Run it inside a transaction."
  def lock_monitoring_approval(organization_id, mission_id, change_set_id, policy_document),
    do:
      ChangeSetStore.lock_monitoring_approval(
        organization_id,
        mission_id,
        change_set_id,
        policy_document
      )

  @doc "Stages operations as changes of the mission's open change set."
  def stage(organization_id, mission_id, head_revision, actor, attrs, ops),
    do: Staging.stage(organization_id, mission_id, head_revision, actor, attrs, ops)

  @doc "Validates and normalizes operations before they are staged or previewed."
  def prepare_ops(organization_id, mission_id, ops),
    do: Staging.prepare_ops(organization_id, mission_id, ops)

  @doc "Previews operations against a base revision without writing."
  def preview(organization_id, mission_id, base_revision, ops, opts \\ []),
    do: Preview.run(organization_id, mission_id, base_revision, ops, opts)

  @doc "Submits a change set for review or apply."
  def submit(organization_id, mission_id, change_set_id, actor, params),
    do: Submission.submit(organization_id, mission_id, change_set_id, actor, params)

  @doc "Records a reviewer's decision on a submitted change set."
  def review(organization_id, mission_id, change_set_id, reviewer, decision, params),
    do: Submission.review(organization_id, mission_id, change_set_id, reviewer, decision, params)

  @doc "Whether submitting the change set is a request for review."
  def needs_approval?(organization_id, mission_id, change_set_id),
    do: Submission.needs_approval?(organization_id, mission_id, change_set_id)

  @doc "Why the viewer cannot review a change set, or nil."
  def review_blocked_reason(organization_id, mission_id, change_set_id, viewer),
    do: Submission.review_blocked_reason(organization_id, mission_id, change_set_id, viewer)

  @doc "Withdraws one staged change."
  def withdraw(mission_id, change_id, actor, discard_any?),
    do: Editing.withdraw(mission_id, change_id, actor, discard_any?)

  @doc "Discards a change set."
  def discard(mission_id, change_set_id, expected_version, actor, discard_any?),
    do: Editing.discard(mission_id, change_set_id, expected_version, actor, discard_any?)

  @doc "Rebases one conflicted operation."
  def rebase(organization_id, mission_id, op_id, resolution, actor, discard_any?),
    do: Editing.rebase(organization_id, mission_id, op_id, resolution, actor, discard_any?)

  @doc "What rolling back to revision `target` would change."
  def plan_rollback(organization_id, mission_id, target),
    do: Rollback.plan(organization_id, mission_id, target)

  # Ledger

  @doc "The mission's ledger head, created with its r1 baseline when missing."
  def ensure_head(organization_id, mission_id),
    do: Ledger.ensure_head(organization_id, mission_id)

  @doc "Locks the ledger head for an apply. Run it inside a transaction."
  def lock_head(organization_id, mission_id), do: Ledger.lock_head(organization_id, mission_id)

  @doc "The ledger entries of one entity."
  def entity_entries(mission_id, kind, entity_id),
    do: Ledger.entity_entries(mission_id, kind, entity_id)

  # Kinds

  @doc "The configuration kind module for a kind name."
  def fetch_kind(kind), do: Kinds.fetch(kind)

  @doc "The configuration kind module for a kind name; raises when it is unknown."
  def fetch_kind!(kind), do: Kinds.fetch!(kind)

  # Read model

  @doc "The mission's current configuration view for a lane."
  def current(organization_id, mission_id, lane \\ "configuration"),
    do: Status.current(organization_id, mission_id, lane)

  @doc "The view of one change set."
  def change_set(mission_id, change_set_id), do: Status.change_set(mission_id, change_set_id)

  @doc "Revisions of the mission's ledger, newest first."
  def list_revisions(organization_id, mission_id, opts \\ []),
    do: Status.list_revisions(organization_id, mission_id, opts)

  @doc "One revision with its entries."
  def get_revision(organization_id, mission_id, number),
    do: Status.get_revision(organization_id, mission_id, number)

  @doc "What changed between two revisions."
  def compare(mission_id, from, to), do: Status.compare(mission_id, from, to)

  @doc "The history of one entity across revisions."
  def entity_history(mission_id, kind, entity_id),
    do: Status.entity_history(mission_id, kind, entity_id)
end
