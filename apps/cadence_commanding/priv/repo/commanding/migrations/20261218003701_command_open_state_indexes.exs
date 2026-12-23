defmodule Cadence.Repo.Migrations.CommandOpenStateIndexes do
  @moduledoc """
  R37: partial indexes for the open-set statement (`Queue.OpenRequests`): the requests that can
  still be queued, releasing, in flight, failed or uncertain, and (for the failure window) the
  rows touched since a time. A settled command is in none of the partial indexes, so the open set
  costs the open rows, not the mission's command history.

  The predicates repeat `Queue.OpenRequests`'s state lists exactly: Postgres uses a partial index
  only when the query's condition implies the index's.
  """
  use Ecto.Migration

  def change do
    create(
      index(:command_requests, [:organization_id, :mission_id, :command_request_id],
        prefix: "commanding",
        name: :command_requests_open_idx,
        where:
          "lifecycle_state = 'queued' OR verification_state IN ('pending', 'failed', 'timed_out')"
      )
    )

    create(
      index(:command_queue_entries, [:organization_id, :mission_id, :command_request_id],
        prefix: "commanding",
        name: :command_queue_entries_open_idx,
        where: "lifecycle_state IN ('pending', 'release_pending')"
      )
    )

    create(
      index(:command_release_attempts, [:organization_id, :mission_id, :command_request_id],
        prefix: "commanding",
        name: :command_release_attempts_open_idx,
        where:
          "lifecycle_state IN ('release_pending', 'release_failed', 'release_uncertain') OR verification_state IN ('pending', 'failed', 'timed_out')"
      )
    )

    create(
      index(
        :command_verifier_instances,
        [:organization_id, :mission_id, :command_request_id],
        prefix: "commanding",
        name: :command_verifier_instances_open_idx,
        where: "lifecycle_state IN ('pending', 'failed', 'timed_out')"
      )
    )

    # The failure window reads the times a row's `occurred_at` is taken from.
    create(
      index(:command_queue_entries, [:organization_id, :mission_id, :enqueued_at],
        prefix: "commanding",
        name: :command_queue_entries_enqueued_at_idx
      )
    )

    create(
      index(:command_release_attempts, [:organization_id, :mission_id, :attempted_at],
        prefix: "commanding",
        name: :command_release_attempts_attempted_at_idx
      )
    )

    create(
      index(:command_release_attempts, [:organization_id, :mission_id, :released_at],
        prefix: "commanding",
        name: :command_release_attempts_released_at_idx
      )
    )

    create(
      index(:command_verifier_instances, [:organization_id, :mission_id, :matched_at],
        prefix: "commanding",
        name: :command_verifier_instances_matched_at_idx
      )
    )

    create(
      index(:command_verifier_instances, [:organization_id, :mission_id, :timeout_at],
        prefix: "commanding",
        name: :command_verifier_instances_timeout_at_idx
      )
    )
  end
end
