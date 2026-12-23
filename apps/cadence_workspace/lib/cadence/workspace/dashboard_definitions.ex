defmodule Cadence.Workspace.DashboardDefinitions do
  @moduledoc """
  Dashboard definitions: documents and their versions, the library of reusable widgets,
  playlists, sharing, settings, presets and per-user preferences.

  This is the feature's public surface (ADR-025 section 4). Everything else under
  `Cadence.Workspace.DashboardDefinitions` is internal, except the value types in `Contracts.*` and the
  version-changed fact in `Contracts.Facts`. Reads (the engine, the screens) and the console use
  the keyed reads and the use-case commands below; they never reach a store.

  Every use case that makes a version current (create, save, restore, duplicate, publish, a
  settings save, adding a library widget to a dashboard) takes `publish_readiness:` in its opts: a
  function of the document that returns its `ValidationResult`. The planner that answers is
  Reads', and Management may not call it, so the console supplies the check (DEC-ORCH-12.6). A
  call without it raises. Committed version changes are announced as
  `Contracts.Facts.publish_version_changed/1`; Management never calls the readers back.

  The functions here forward one call to the module that owns it.
  """

  alias Cadence.Workspace.DashboardDefinitions.{
    Authoring,
    ConfigAudit,
    Creation,
    DirectoryActions,
    DocumentCodec,
    Documents,
    DocumentStore,
    LibraryAuthoring,
    LibraryLifecycle,
    LibraryStore,
    PlaylistAuthoring,
    PlaylistStore,
    SettingsAuthoring,
    Snapshots,
    StatelessAuthoring,
    UserPreferences
  }

  alias Cadence.Workspace.DashboardDefinitions.{Library, Sharing}

  ## Keyed reads

  @doc "The dashboard's current document."
  def fetch_document(organization_id, mission_id, dashboard_id),
    do: Documents.fetch(organization_id, mission_id, dashboard_id)

  @doc "The published document, or `{:error, :dashboard_not_published}`."
  def fetch_published_document(organization_id, mission_id, dashboard_id),
    do: Documents.fetch_published(organization_id, mission_id, dashboard_id)

  @doc "The document for `mode` (`:view` or `:edit`): archived dashboards open for neither."
  def fetch_document_for_mode(organization_id, mission_id, dashboard_id, mode),
    do: Documents.fetch_for_mode(organization_id, mission_id, dashboard_id, mode)

  @doc "One dashboard's summary row."
  def fetch_summary(organization_id, mission_id, dashboard_id),
    do: Documents.fetch_summary(organization_id, mission_id, dashboard_id)

  @doc "The mission's active dashboards, as summaries."
  def list_summaries(organization_id, mission_id),
    do: Documents.list_summaries(organization_id, mission_id)

  @doc "The mission's archived dashboards, as summaries."
  def list_archived_summaries(organization_id, mission_id),
    do: Documents.list_archived_summaries(organization_id, mission_id)

  @doc "One saved version."
  def fetch_version(organization_id, mission_id, dashboard_id, version),
    do: Documents.fetch_version(organization_id, mission_id, dashboard_id, version)

  @doc "Every saved version, oldest first."
  def list_versions(organization_id, mission_id, dashboard_id),
    do: Documents.list_versions(organization_id, mission_id, dashboard_id)

  @doc "The dashboard's activity history, a page at a time."
  def history(organization_id, mission_id, dashboard_id, query),
    do: Documents.history(organization_id, mission_id, dashboard_id, query)

  @doc "The dashboard's lifecycle events, newest first."
  def list_lifecycle_events(organization_id, mission_id, dashboard_id),
    do: DocumentStore.list_lifecycle_events(organization_id, mission_id, dashboard_id)

  @doc "One lifecycle event."
  def fetch_lifecycle_event(organization_id, mission_id, lifecycle_event_id),
    do: DocumentStore.fetch_lifecycle_event(organization_id, mission_id, lifecycle_event_id)

  @doc "The lifecycle events of the given types in any of `mission_ids` since `since`, newest first, one read."
  def list_mission_lifecycle_events(organization_id, mission_ids, event_types, since),
    do: Documents.list_mission_lifecycle_events(organization_id, mission_ids, event_types, since)

  @doc "`%{dashboard_id => name}` of the missions' dashboards, active and archived, one read."
  def dashboard_names(organization_id, mission_ids),
    do: Documents.dashboard_names(organization_id, mission_ids)

  @doc "The missions' dashboard configuration changes since `since` as organization audit lines (each with its `mission_id`), one read."
  def list_config_audit(organization_id, mission_ids, since),
    do: ConfigAudit.list(organization_id, mission_ids, since)

  @doc "A pinned library widget version."
  def fetch_library_version(organization_id, mission_id, item_id, version),
    do: Library.fetch_library_version(organization_id, mission_id, item_id, version)

  @doc "The document with each library placement replaced by the exact version it pins."
  def resolve_library_placements(document), do: Library.resolve_document(document)

  @doc "An active share link, or why it is not."
  def fetch_active_share(organization_id, mission_id, share_id),
    do: Sharing.fetch_active_share(organization_id, mission_id, share_id)

  @doc "A snapshot, or its deletion tombstone."
  def fetch_snapshot(organization_id, mission_id, snapshot_id),
    do: Sharing.fetch_snapshot(organization_id, mission_id, snapshot_id)

  @doc "The user's stars and last views in the mission."
  def list_preferences(organization_id, mission_id, user_id),
    do: UserPreferences.list(organization_id, mission_id, user_id)

  @doc "The library page: items, their dashboards and the selected item's consumers."
  def load_library(organization_id, mission_id, query),
    do: LibraryStore.load(organization_id, mission_id, query)

  @doc "The active dashboards that place a library item: `[%{id, name, placements, ...}]`."
  def library_item_dashboards(organization_id, mission_id, item_id),
    do: LibraryLifecycle.used_by(organization_id, mission_id, item_id)

  @doc "The playlists that name a dashboard."
  def playlists_using_dashboard(organization_id, mission_id, dashboard_id),
    do: PlaylistStore.using_dashboard(organization_id, mission_id, dashboard_id)

  @doc "`:ok` when the scope may author dashboards in the mission."
  def authorize_authoring(scope, mission_id), do: Authoring.authorize(scope, mission_id)

  ## Use cases

  @doc "Creates a blank, cloned or imported dashboard (see `Creation.create/5`)."
  def create_dashboard(scope, mission_id, model, input, opts),
    do: Creation.create(scope, mission_id, model, input, opts)

  @doc "Runs a directory command: star, archive, restore or duplicate."
  def run_directory_command(scope, mission_id, event, input, opts),
    do: DirectoryActions.execute(scope, mission_id, event, input, opts)

  @doc "Records that the user opened the dashboard."
  def record_view(organization_id, mission_id, user_id, dashboard_id, opts \\ []),
    do: UserPreferences.record_view(organization_id, mission_id, user_id, dashboard_id, opts)

  @doc "The staged document for `commands` on `base_version`; nothing is written."
  def preview_commands(scope, mission_id, dashboard_id, base_version, commands),
    do: StatelessAuthoring.preview(scope, mission_id, dashboard_id, base_version, commands)

  @doc "Saves `commands` on `base_version` as the next current version."
  def save_commands(scope, mission_id, dashboard_id, base_version, commands, message, opts),
    do:
      StatelessAuthoring.save(
        scope,
        mission_id,
        dashboard_id,
        base_version,
        commands,
        message,
        opts
      )

  @doc "Replays `commands` onto the latest version, skipping the ones that no longer apply."
  def rebase_commands(scope, mission_id, dashboard_id, commands),
    do: StatelessAuthoring.rebase(scope, mission_id, dashboard_id, commands)

  @doc "A new dashboard from `base_version` with `commands` replayed."
  def copy_dashboard(scope, mission_id, dashboard_id, base_version, commands, attrs, opts),
    do:
      StatelessAuthoring.copy(
        scope,
        mission_id,
        dashboard_id,
        base_version,
        commands,
        attrs,
        opts
      )

  @doc "Restores `version` as the next current version, observed at `expected_version`."
  def restore_version(scope, mission_id, dashboard_id, version, expected_version, opts),
    do:
      StatelessAuthoring.restore(scope, mission_id, dashboard_id, version, expected_version, opts)

  @doc "Runs a settings or sharing command on one dashboard."
  def run_settings_command(scope, mission_id, dashboard_id, event, input, opts),
    do: SettingsAuthoring.execute(scope, mission_id, dashboard_id, event, input, opts)

  @doc "Takes a snapshot of one dashboard."
  def create_snapshot(scope, mission_id, dashboard_id, input),
    do: Snapshots.create(scope, mission_id, dashboard_id, input)

  @doc "Deletes a snapshot, leaving its tombstone."
  def delete_snapshot(scope, mission_id, snapshot_id),
    do: Snapshots.delete(scope, mission_id, snapshot_id)

  @doc "Records that a dashboard's export bundle was produced."
  def record_deployment(organization_id, mission_id, document, artifact, environment, opts \\ []),
    do:
      Sharing.record_deployment(
        organization_id,
        mission_id,
        document,
        artifact,
        environment,
        opts
      )

  @doc "The governed export bundle for a document."
  def encode_bundle(document, opts \\ []), do: DocumentCodec.encode_bundle(document, opts)

  @doc "Runs a library command: create an item, add a version or pin a widget to a dashboard."
  def run_library_command(scope, mission_id, event, input, opts),
    do: LibraryAuthoring.execute(scope, mission_id, event, input, opts)

  @doc "Renames or redescribes a library item."
  def update_library_item(
        scope,
        mission_id,
        item_id,
        input,
        expected_version,
        expected_updated_at \\ nil
      ),
      do:
        LibraryLifecycle.update_item(
          scope,
          mission_id,
          item_id,
          input,
          expected_version,
          expected_updated_at
        )

  @doc "Retires a library item that no dashboard places."
  def retire_library_item(
        scope,
        mission_id,
        item_id,
        expected_version,
        expected_updated_at \\ nil
      ),
      do:
        LibraryLifecycle.retire_item(
          scope,
          mission_id,
          item_id,
          expected_version,
          expected_updated_at
        )

  @doc "Creates a playlist."
  def create_playlist(scope, mission_id, input),
    do: PlaylistAuthoring.create(scope, mission_id, input)

  @doc "Updates a playlist observed at `expected_updated_at`."
  def update_playlist(scope, mission_id, playlist_id, input, expected_updated_at),
    do: PlaylistAuthoring.update(scope, mission_id, playlist_id, input, expected_updated_at)

  @doc "Deletes a playlist."
  def delete_playlist(scope, mission_id, playlist_id),
    do: PlaylistAuthoring.delete(scope, mission_id, playlist_id)
end
