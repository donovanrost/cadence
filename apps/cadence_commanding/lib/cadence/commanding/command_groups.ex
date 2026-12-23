defmodule Cadence.Commanding.CommandGroups do
  @moduledoc """
  Control's command groups: one operator intent (N targets x K commands) reviewed, approved and
  aborted as a unit (docs/apogee/domain/group-requests.md). The public surface the console and
  Reads call.

  Each function forwards to the module that owns the rule; none of them decides anything here.
  Two-person approval and self-approval refusal stay in `GroupDecision`, release authorization in
  `GroupRelease` and abort authorization in `GroupAbort`. Queueing, release and verification of
  the members are `Cadence.Commanding.Queue`.
  """

  alias Cadence.Commanding.CommandGroups.Contracts.CommandGroup
  alias Cadence.Commanding.CommandGroups.{GroupAbort, GroupDecision, GroupNotes, GroupSubmission}
  alias Cadence.Commanding.CommandGroups.GroupRelease
  alias Cadence.Commanding.CommandGroups.Validation
  alias Cadence.Commanding.Queue.Groups.{ExpiryAcknowledgement, GroupStore}

  @doc "Submits a command group draft for approval; see `GroupSubmission.submit/4`."
  def submit(scope, mission_id, draft, opts),
    do: GroupSubmission.submit(scope, mission_id, draft, opts)

  @doc "An approver's decision on a group; see `GroupDecision.decide/4`."
  def decide(scope, mission_id, group_id, decision),
    do: GroupDecision.decide(scope, mission_id, group_id, decision)

  @doc "The token an approver's decision must carry; see `GroupDecision.review_token/1`."
  @spec review_token(CommandGroup.t()) :: binary()
  def review_token(%CommandGroup{} = group), do: GroupDecision.review_token(group)

  @doc "Adds a note to a group's log; see `GroupNotes.add/4`."
  def add_note(scope, mission_id, group_id, note),
    do: GroupNotes.add(scope, mission_id, group_id, note)

  @doc "Aborts a group; see `GroupAbort.abort/4`."
  def abort(scope, mission_id, group_id, reason),
    do: GroupAbort.abort(scope, mission_id, group_id, reason)

  @doc "Cancels one queued request of a group; see `GroupAbort.cancel_request/4`."
  def cancel_request(scope, mission_id, request_id, reason),
    do: GroupAbort.cancel_request(scope, mission_id, request_id, reason)

  @doc "`command.abort` for the console; see `GroupAbort.capabilities/1`."
  def abort_capabilities(scope), do: GroupAbort.capabilities(scope)

  @doc "A release refusal as the console's reason document; see `GroupRelease.encode_reason/3`."
  def encode_release_reason(term, organization_id, mission_id),
    do: GroupRelease.encode_reason(term, organization_id, mission_id)

  @doc "Validates a group draft against the active basis; see `Validation.validate/4`."
  def validate(organization_id, mission_id, requested_by, draft),
    do: Validation.validate(organization_id, mission_id, requested_by, draft)

  @doc "The size bounds of a group; see `Validation.bounds/0`."
  def bounds, do: Validation.bounds()

  @doc "One group; see `GroupStore.fetch/4`."
  def fetch(organization_id, mission_id, group_id),
    do: GroupStore.fetch(organization_id, mission_id, group_id)

  @doc "Several groups in one read, by id; see `GroupStore.fetch_many/3`."
  def fetch_many(organization_id, mission_id, group_ids),
    do: GroupStore.fetch_many(organization_id, mission_id, group_ids)

  @doc "Titles of several groups in one read; see `GroupStore.titles/3`."
  def titles(organization_id, mission_id, group_ids),
    do: GroupStore.titles(organization_id, mission_id, group_ids)

  @doc "One group by its submit operation id; see `GroupStore.fetch_by_operation/3`."
  def fetch_by_operation(organization_id, mission_id, operation_id),
    do: GroupStore.fetch_by_operation(organization_id, mission_id, operation_id)

  @doc "A group's members in target order; see `GroupStore.members/3`."
  def members(organization_id, mission_id, group_id),
    do: GroupStore.members(organization_id, mission_id, group_id)

  @doc "The ids of a group's members, without their rows; see `GroupStore.member_ids/3`."
  def member_ids(organization_id, mission_id, group_id),
    do: GroupStore.member_ids(organization_id, mission_id, group_id)

  @doc "A group's members at some target indexes; see `GroupStore.members_at/5`."
  def members_at(organization_id, mission_id, group_id, target_indexes),
    do: GroupStore.members_at(organization_id, mission_id, group_id, target_indexes, nil)

  @doc "The pending queue entry of each request; see `GroupStore.pending_entry_ids/3`."
  def pending_entry_ids(organization_id, mission_id, request_ids),
    do: GroupStore.pending_entry_ids(organization_id, mission_id, request_ids)

  # The write half of the expired-group attention source (the items are `Commanding.ExpiredGroupAttention`).

  @doc "The group `expired` events of the last 7 days; see `ExpiryAcknowledgement.events/2`."
  def expired_events(organization_id, mission_id),
    do: ExpiryAcknowledgement.events(organization_id, mission_id)

  @doc "Marks an expired group as seen; see `ExpiryAcknowledgement.acknowledge/3`."
  def acknowledge_expired(scope, mission_id, group_id),
    do: ExpiryAcknowledgement.acknowledge(scope, mission_id, group_id)
end
