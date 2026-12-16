defmodule Cadence.Workspace.OrganizationAudit.BuildRow do
  @moduledoc false

  use Ecto.Schema

  @primary_key {:organization_id, :string, autogenerate: false}
  @schema_prefix "workspace"
  schema "organization_audit_builds" do
    field(:built_at, :utc_datetime_usec)
  end
end
