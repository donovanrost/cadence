defmodule Cadence.Repo.Migrations.FleetDirectoryViews do
  @moduledoc """
  The fleet directory (ADR-026 section 4): two read-only views over the spacecraft and source
  endpoint tables, carrying only identity. They are the one read other areas may make across the
  fleet's tables. The columns are the refs of `Cadence.Management.FleetDirectory.Contracts`, plus
  the organization and mission each row is scoped to.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE VIEW management.fleet_spacecraft_directory AS
    SELECT spacecraft_id, mission_id, organization_id, display_name, scid, lifecycle_state
    FROM management.mission_spacecraft
    """)

    execute("""
    CREATE VIEW management.fleet_source_endpoint_directory AS
    SELECT source_endpoint_id AS id, mission_id, organization_id, spacecraft_id, scid, source_ref,
           display_name
    FROM management.mission_source_endpoints
    """)
  end

  def down do
    execute("DROP VIEW management.fleet_source_endpoint_directory")
    execute("DROP VIEW management.fleet_spacecraft_directory")
  end
end
