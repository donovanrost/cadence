defmodule Cadence.Contribution.Audit.Source do
  @moduledoc """
  One source of the organization audit: the records of one area, turned into audit events.

  The deployment lists its sources, in the order the log merges them, in
  `config :cadence_workspace, :organization_audit_sources`. `OrganizationAudit.Projection` asks each
  source once for all of the organization's missions (`{:missions, ids}`) and once for the
  organization itself (`:organization`), for the entries since the organization's last build, and
  keeps them in the Workspace table. A source holds every entry
  (never a cap) and reads only the tables of the area that owns it, so a source moves into that
  area when the area is extracted.

  `entries_since/3` returns audit events (`id`, `at`, `actor`, `kind`, `action`, `target`,
  `mission`, `reason`, and any extra fields the console shows) in the order the source gives them.
  For `{:missions, ids}` every event also carries `mission_id` (the mission it belongs to, one of
  `ids`; `Event.new/5` takes it as `mission_id:`), and the subsequence of any one mission is in the
  order a read of that mission alone would give. The projection derives the mission's name, its
  position and the event's key from that id, and drops an event whose mission is not in `ids`.
  A source answers `{:missions, ids}` with a fixed number of statements, not one per mission.

  `since` is `nil` for a first build (everything) or the build's watermark less an overlap for late
  commits. A source with a time column applies it in SQL (a performance contract); it may still
  return older entries (the projection drops them), but never fewer than those at or after
  `since`. A source with nothing for a scope returns `[]`.
  """

  @type scope :: {:missions, [binary()]} | :organization

  @callback entries_since(organization_id :: binary(), scope(), since :: DateTime.t() | nil) ::
              [map()]
end
