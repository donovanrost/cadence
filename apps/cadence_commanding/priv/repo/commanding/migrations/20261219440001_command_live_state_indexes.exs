defmodule Cadence.Repo.Migrations.CommandLiveStateIndexes do
  @moduledoc """
  R144 (QA-14102): partial indexes for exactly the states a request is *live* in
  (`Queue.OpenRequests.counts/4`): queued, or its verification pending, or a release pending.

  The R37 open-state indexes also hold every failed and timed-out request (a failure stays in them
  for good), so a count that reads them reads the mission's failure history too. These hold the
  live rows only: a request leaves them when it is released and verified, or fails.

  The predicates repeat the statement's conditions exactly: Postgres uses a partial index only when
  the query's condition implies the index's. Queue entries (`command_queue_entries_open_idx`, pending
  and release pending) and verifiers (`command_verifier_instances_timeout_org_scope_idx`) already
  serve the live states by themselves.
  """
  use Ecto.Migration

  def change do
    create(
      index(:command_requests, [:organization_id, :mission_id, :command_request_id],
        prefix: "commanding",
        name: :command_requests_live_idx,
        where: "lifecycle_state = 'queued' OR verification_state = 'pending'"
      )
    )

    create(
      index(:command_release_attempts, [:organization_id, :mission_id, :command_request_id],
        prefix: "commanding",
        name: :command_release_attempts_live_idx,
        where: "lifecycle_state = 'release_pending' OR verification_state = 'pending'"
      )
    )
  end
end
