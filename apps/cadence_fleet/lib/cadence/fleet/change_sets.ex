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

  @doc "The ledger entries of several entities of one kind in one statement: `%{entity_id => entries}`."
  def entity_entries_many(mission_id, kind, entity_ids),
    do: Ledger.entity_entries_many(mission_id, kind, entity_ids)

  # Kinds

  @doc "The configuration kind module for a kind name."
  def fetch_kind(kind), do: Kinds.fetch(kind)

  @doc "The configuration kind module for a kind name; raises when it is unknown."
  def fetch_kind!(kind), do: Kinds.fetch!(kind)

  # Read model

  @doc "The mission's current configuration view for a lane."
  def current(organization_id, mission_id, lane \\ "configuration"),
    do: Status.current(organization_id, mission_id, lane)

  @doc "The active configuration set's staged count, oldest staged time and authors, without its changes (`Status.staging_summary/1`)."
  def staging_summary(mission_id), do: Status.staging_summary(mission_id)

  @doc "The view of one change set."
  def change_set(mission_id, change_set_id), do: Status.change_set(mission_id, change_set_id)

  @doc "Revisions of the mission's ledger, newest first."
  def list_revisions(organization_id, mission_id, opts \\ []),
    do: Status.list_revisions(organization_id, mission_id, opts)

  @doc "Applied revisions of all of `mission_ids` since `since`, one read (`Status.applied_revisions/3`)."
  def applied_revisions(organization_id, mission_ids, since),
    do: Status.applied_revisions(organization_id, mission_ids, since)

  @doc "One revision with a page of its entries (`limit`, `after`)."
  def get_revision(organization_id, mission_id, number, opts \\ []),
    do: Status.get_revision(organization_id, mission_id, number, opts)

  @doc "What changed between two revisions: a page of entities (`limit`, `after`)."
  def compare(mission_id, from, to, opts \\ []), do: Status.compare(mission_id, from, to, opts)

  @doc "A page of the revisions touching one entity, newest first (`limit`, `before`)."
  def entity_revisions(organization_id, mission_id, kind, entity_id, opts \\ []),
    do: Status.entity_revisions(organization_id, mission_id, kind, entity_id, opts)

  @doc "The newest `count` revisions touching an entity under any of `kinds`, with its entries."
  def recent_revisions(organization_id, mission_id, kinds, entity_id, count),
    do: Status.recent_revisions(organization_id, mission_id, kinds, entity_id, count)
end
