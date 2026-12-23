defmodule Cadence.Repo.Migrations.ActivationExecutionsMissionIndex do
  @moduledoc """
  R44 (QA-2107): the activation-apply attention source reads a mission's failed or in-progress
  executions and the successes that follow them. `activation_executions` had only its primary key
  and the request key, so every read was a scan of the table; this index answers it by mission,
  status and start time.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE INDEX activation_executions_mission_status_idx ON fleet.activation_executions
      USING btree (organization_id, mission_id, status, started_at)
    """)
  end

  def down, do: execute("DROP INDEX fleet.activation_executions_mission_status_idx")
end
