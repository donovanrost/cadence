defmodule Cadence.Management.Spacecraft.Contracts.ArchiveListener do
  @moduledoc """
  What a downstream area does when spacecraft are archived (ADR-026 section 2, S7a). Fleet owns the
  archive and may not name a downstream area, so each area that must react (ground network
  recomputes the predicted passes) implements this behaviour in its own feature, and the
  composition lists the implementations.

  Inversion (DEC-SP-4): config :cadence_management, :spacecraft_archive_listeners

  `spacecraft_archived/3` runs in the archive's own transaction (or, with none open, right after
  the update), so anything it stages commits or rolls back with the archive. It returns `:ok`; a
  listener that cannot do its work raises, which rolls the archive back as before.
  """

  @callback spacecraft_archived(
              organization_id :: String.t(),
              mission_id :: String.t(),
              spacecraft_ids :: [String.t()]
            ) :: :ok
end
