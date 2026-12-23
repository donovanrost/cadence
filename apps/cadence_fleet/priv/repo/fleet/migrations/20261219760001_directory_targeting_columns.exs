defmodule Cadence.Repo.Migrations.DirectoryTargetingColumns do
  @moduledoc """
  R76 (QA-1902, QA-4101, DEC-R76-1): the fleet directory also answers "of which profile and plane".
  A template's target (profile, plane or ids) is resolved by Contact planning in SQL over the
  directory instead of over the whole roster. `plane` is the integer rule Fleet uses everywhere
  (`SpacecraftMetadata.integer/2`): the metadata is stored wrapped (`{"value": ...}`), a whole
  number or a string of digits counts, else NULL. Columns are appended, so existing readers hold.
  """
  use Ecto.Migration

  def up do
    execute("""
    CREATE OR REPLACE VIEW fleet.fleet_spacecraft_directory AS
     SELECT mission_spacecraft.spacecraft_id,
        mission_spacecraft.mission_id,
        mission_spacecraft.organization_id,
        mission_spacecraft.display_name,
        mission_spacecraft.scid,
        mission_spacecraft.lifecycle_state,
        mission_spacecraft.spacecraft_type_id,
        CASE WHEN (coalesce(mission_spacecraft.metadata->'value', mission_spacecraft.metadata)->>'plane') ~ '^[+-]{0,1}[0-9]{1,18}$'
          THEN (coalesce(mission_spacecraft.metadata->'value', mission_spacecraft.metadata)->>'plane')::bigint END AS plane
       FROM fleet.mission_spacecraft
    """)
  end

  def down do
    execute("""
    CREATE OR REPLACE VIEW fleet.fleet_spacecraft_directory AS
     SELECT mission_spacecraft.spacecraft_id,
        mission_spacecraft.mission_id,
        mission_spacecraft.organization_id,
        mission_spacecraft.display_name,
        mission_spacecraft.scid,
        mission_spacecraft.lifecycle_state
       FROM fleet.mission_spacecraft
    """)
  end
end
