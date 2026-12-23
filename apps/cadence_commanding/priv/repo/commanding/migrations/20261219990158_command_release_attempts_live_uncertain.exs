defmodule Cadence.Repo.Migrations.CommandReleaseAttemptsLiveUncertain do
  @moduledoc """
  R158 (QA-MS3f01): `command_release_attempts_live_idx` (R144) holds the attempts that are
  `release_pending` or verifying. The open-request read of the Commands list
  (`CommandGroupViews.MemberStages`) also counts a `release_uncertain` attempt as still open, and
  Postgres uses a partial index only when the query's condition implies the index's, so it fell back
  to `command_release_attempts_open_idx`, which holds every failed release and failed verification
  too (1,920 attempts, 1,216 heap pages on the aged restore, to return none).

  The live index now holds the uncertain attempts as well. The count's condition (`release_pending`
  or a pending verification) still implies it, and the open-request read's now does too. An
  uncertain attempt is open until an operator resolves it, so it is a handful of rows.
  """
  use Ecto.Migration

  def up do
    execute("DROP INDEX commanding.command_release_attempts_live_idx")

    execute("""
    CREATE INDEX command_release_attempts_live_idx ON commanding.command_release_attempts
      (organization_id, mission_id, command_request_id)
      WHERE lifecycle_state IN ('release_pending', 'release_uncertain')
         OR verification_state = 'pending'
    """)
  end

  def down do
    execute("DROP INDEX commanding.command_release_attempts_live_idx")

    execute("""
    CREATE INDEX command_release_attempts_live_idx ON commanding.command_release_attempts
      (organization_id, mission_id, command_request_id)
      WHERE lifecycle_state = 'release_pending' OR verification_state = 'pending'
    """)
  end
end
