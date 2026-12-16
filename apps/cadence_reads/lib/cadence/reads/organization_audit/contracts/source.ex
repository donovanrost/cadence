defmodule Cadence.Reads.OrganizationAudit.Contracts.Source do
  @moduledoc """
  One source of the organization audit: the records of one area, turned into audit events.

  The deployment lists its sources, in the order the log merges them, in
  `config :cadence_reads, :organization_audit_sources`. `OrganizationAudit.Projection` asks each
  source, for every mission and for the organization itself, for the entries since the
  organization's last build, and keeps them in the Workspace table. A source holds every entry
  (never a cap) and reads only the tables of the area that owns it, so a source moves into that
  area when the area is extracted.

  `entries_since/3` returns audit events (`id`, `at`, `actor`, `kind`, `action`, `target`,
  `mission`, `reason`, and any extra fields the console shows) in the order the source gives them.
  `since` is `nil` for a first build (everything) or the build's watermark less an overlap for late
  commits; a source may return older entries (the projection drops them), but never fewer than
  those at or after `since`. A source with nothing for a scope returns `[]`.
  """

  @type scope :: {:mission, binary()} | :organization

  @callback entries_since(organization_id :: binary(), scope(), since :: DateTime.t() | nil) ::
              [map()]
end
