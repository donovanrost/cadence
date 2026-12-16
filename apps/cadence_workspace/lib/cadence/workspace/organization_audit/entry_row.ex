defmodule Cadence.Workspace.OrganizationAudit.EntryRow do
  @moduledoc false

  use Ecto.Schema

  @primary_key false
  @schema_prefix "workspace"
  schema "organization_audit_entries" do
    field(:organization_id, :string, primary_key: true)
    field(:entry_key, :string, primary_key: true)
    field(:entry_id, :string)
    field(:at, :utc_datetime_usec)
    field(:kind, :string)
    field(:action, :string)
    field(:reason, :string)
    field(:actor, :map)
    field(:target, :map)
    field(:mission, :map)
    field(:extra, :binary)
    field(:scope_mission_id, :string)
    field(:mission_pos, :integer)
    field(:source_pos, :integer)
    field(:seq, :integer)
  end
end
