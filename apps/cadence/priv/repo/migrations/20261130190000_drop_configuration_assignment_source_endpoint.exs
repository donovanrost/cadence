defmodule Cadence.Repo.Migrations.DropConfigurationAssignmentSourceEndpoint do
  use Ecto.Migration

  # #1191: a spacecraft's telemetry binds its managed source endpoint, where routed downlink lands,
  # so a configuration no longer names one. Dev data is disposable; nothing is backfilled.
  def change do
    alter table(:spacecraft_configuration_assignments) do
      remove(:source_endpoint_id, :text, collation: "C")
    end
  end
end
