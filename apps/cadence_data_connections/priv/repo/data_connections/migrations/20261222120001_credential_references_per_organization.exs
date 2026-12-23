defmodule Cadence.Repo.Migrations.CredentialReferencesPerOrganization do
  @moduledoc """
  #1295: a data-source credential reference is a name the organization chooses for its own secret,
  so it is unique within the organization, not across every tenant. The key becomes
  `(organization_id, credentials_ref)`, and the events and data-source definitions point at it with
  both columns. Two organizations can then hold the same reference name, and neither one's writes
  depend on the other's.

  Existing references are already globally unique, so the new key holds for them as they are.
  """
  use Ecto.Migration

  def up do
    execute("""
    ALTER TABLE data_connections.data_source_credential_events
      DROP CONSTRAINT data_source_credential_events_ref_fk
    """)

    execute("""
    ALTER TABLE data_connections.data_source_definitions
      DROP CONSTRAINT data_source_definitions_credentials_ref_fk
    """)

    execute("""
    ALTER TABLE data_connections.data_source_credential_references
      DROP CONSTRAINT data_source_credential_references_pkey,
      ADD CONSTRAINT data_source_credential_references_pkey
        PRIMARY KEY (organization_id, credentials_ref)
    """)

    execute("""
    ALTER TABLE data_connections.data_source_credential_events
      ADD CONSTRAINT data_source_credential_events_ref_fk
        FOREIGN KEY (organization_id, credentials_ref)
        REFERENCES data_connections.data_source_credential_references(organization_id, credentials_ref)
    """)

    execute("""
    ALTER TABLE data_connections.data_source_definitions
      ADD CONSTRAINT data_source_definitions_credentials_ref_fk
        FOREIGN KEY (organization_id, credentials_ref)
        REFERENCES data_connections.data_source_credential_references(organization_id, credentials_ref)
    """)

    execute("DROP INDEX data_connections.data_source_credential_events_ref_time_idx")

    execute("""
    CREATE INDEX data_source_credential_events_ref_time_idx
      ON data_connections.data_source_credential_events
      USING btree (organization_id, credentials_ref, occurred_at)
    """)
  end

  def down do
    execute("DROP INDEX data_connections.data_source_credential_events_ref_time_idx")

    execute("""
    CREATE INDEX data_source_credential_events_ref_time_idx
      ON data_connections.data_source_credential_events USING btree (credentials_ref, occurred_at)
    """)

    execute("""
    ALTER TABLE data_connections.data_source_definitions
      DROP CONSTRAINT data_source_definitions_credentials_ref_fk
    """)

    execute("""
    ALTER TABLE data_connections.data_source_credential_events
      DROP CONSTRAINT data_source_credential_events_ref_fk
    """)

    execute("""
    ALTER TABLE data_connections.data_source_credential_references
      DROP CONSTRAINT data_source_credential_references_pkey,
      ADD CONSTRAINT data_source_credential_references_pkey PRIMARY KEY (credentials_ref)
    """)

    execute("""
    ALTER TABLE data_connections.data_source_credential_events
      ADD CONSTRAINT data_source_credential_events_ref_fk FOREIGN KEY (credentials_ref)
        REFERENCES data_connections.data_source_credential_references(credentials_ref)
    """)

    execute("""
    ALTER TABLE data_connections.data_source_definitions
      ADD CONSTRAINT data_source_definitions_credentials_ref_fk FOREIGN KEY (credentials_ref)
        REFERENCES data_connections.data_source_credential_references(credentials_ref)
    """)
  end
end
