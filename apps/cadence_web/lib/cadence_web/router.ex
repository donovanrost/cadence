defmodule CadenceWeb.Router do
  use CadenceWeb, :router

  require CadenceWeb.Console.DevIngestRoutes, as: DevIngestRoutes

  @dev_ingest_routes Application.compile_env(:cadence_web, :dev_ingest_routes, false)

  pipeline :browser do
    plug(:accepts, ["html"])
    plug(:fetch_session)
    plug(:protect_from_forgery)
    plug(:put_secure_browser_headers)
    plug(CadenceWeb.Plugs.FetchBrowserCurrentScope)
  end

  pipeline :require_authenticated_scope do
    plug(CadenceWeb.Plugs.RequireAuthenticatedScope)
  end

  pipeline :api do
    plug(:accepts, ["json"])
  end

  # Apogee console SPA JSON API: same-origin browser session cookie, CSRF
  # token in the x-csrf-token header on writes, JSON problems on failure.
  pipeline :console_api do
    plug(:accepts, ["json"])
    plug(:fetch_session)
    plug(:put_secure_browser_headers)
    plug(CadenceWeb.Console.Plugs.APISession)
  end

  # L5: sign-in and invitation links, which work signed out (CSRF still enforced).
  pipeline :console_auth_api do
    plug(:accepts, ["json"])
    plug(:fetch_session)
    plug(:put_secure_browser_headers)
    plug(CadenceWeb.Console.Plugs.AuthAPISession)
  end

  pipeline :console_mission do
    plug(CadenceWeb.Console.Plugs.MissionScope)
    # R50a: `scid:<n>` in a `:spacecraft_id` segment is that spacecraft's id.
    plug(CadenceWeb.Console.Plugs.SpacecraftRef)
  end

  pipeline :console_organization do
    plug(CadenceWeb.Console.Plugs.OrganizationScope)
  end

  # Kubelet probes do not carry browser sessions or API credentials.
  # Only coarse process/database readiness is exposed here.
  scope "/health", CadenceWeb do
    pipe_through(:api)
    get("/live", HealthController, :live)
    get("/ready", HealthController, :ready)
  end

  # Dev only (#745): the mail the Local adapter holds, at /dev/mailbox and /dev/mailbox/json, so a
  # seed working through the public API can read an invitation link. Compiled in only when
  # dev.exs sets :dev_routes; there is no such route in test or prod builds.
  if Application.compile_env(:cadence_web, :dev_routes, false) do
    scope "/dev" do
      forward("/mailbox", Plug.Swoosh.MailboxPreview)
    end
  end

  # Console SPA document. Every client-side route returns the same shell; unauthenticated GETs
  # redirect to /console/sign-in and come back here. The auth screens are served without a
  # session (the SPA routes them); the site root opens the console.
  scope "/console", CadenceWeb.Console do
    pipe_through(:browser)

    get("/sign-in", SPAController, :index)
    get("/invitations/:token", SPAController, :index)
    get("/no-organization", SPAController, :index)
  end

  scope "/", CadenceWeb.Console do
    pipe_through(:browser)

    get("/", SPAController, :root)
  end

  scope "/console", CadenceWeb.Console do
    pipe_through([:browser, :require_authenticated_scope])

    get("/", SPAController, :index)
    get("/*path", SPAController, :index)
  end

  # L5 auth JSON (owner: api-ops). Contract: docs/apogee/api/session.md
  scope "/api/v1/auth", CadenceWeb.Console do
    pipe_through(:console_auth_api)

    post("/sign-in", Platform.SignInController, :create)
    get("/invitations/:token", Platform.InvitationLinkController, :show)
    post("/invitations/:token/accept", Platform.InvitationLinkController, :accept)
    post("/invitations/:token/decline", Platform.InvitationLinkController, :decline)
  end

  scope "/api/v1", CadenceWeb.Console do
    pipe_through(:console_api)

    get("/session", Platform.SessionController, :show)
    delete("/session", Platform.SessionController, :delete)
    put("/session/organization", Platform.SessionController, :update_organization)
    # L6 admin mode step-up (owner: api-ops). Contract: docs/apogee/api/session.md
    post("/session/admin-mode", Platform.SessionController, :enter_admin_mode)
    delete("/session/admin-mode", Platform.SessionController, :leave_admin_mode)

    # L7 platform admin area (owner: api-ops). Contract: docs/apogee/api/admin.md
    scope "/admin" do
      get("/organizations", Platform.AdminController, :organizations)
      get("/organizations/slug", Platform.AdminController, :slug)
      post("/organizations", Platform.AdminController, :create_organization)
      get("/organizations/:id", Platform.AdminController, :organization)
      post("/organizations/:id/invitations", Platform.AdminController, :invite)
      delete("/organizations/:id/invitations/:invitation_id", Platform.AdminController, :withdraw)
      get("/service-identities", Platform.AdminController, :service_identities)
      post("/service-identities", Platform.AdminController, :issue)
      post("/service-identities/:id/rotate", Platform.AdminController, :rotate)
      delete("/service-identities/:id", Platform.AdminController, :revoke)
      get("/runtime", Platform.AdminController, :runtime)
      get("/audit", Platform.AdminController, :audit)
    end

    # -- Account (owner: api): the signed-in user's own password and sessions.
    put("/account/password", Platform.AccountController, :change_password)
    get("/account/sessions", Platform.AccountController, :sessions)
    delete("/account/sessions", Platform.AccountController, :revoke_others)
    delete("/account/sessions/:session_id", Platform.AccountController, :revoke_session)
    # L21: my pending invitations (the token path stays server-rendered, /invitations/:token).
    get("/account/invitations", Platform.AccountInvitationController, :index)

    post(
      "/account/invitations/:invitation_id/accept",
      Platform.AccountInvitationController,
      :accept
    )

    post(
      "/account/invitations/:invitation_id/decline",
      Platform.AccountInvitationController,
      :decline
    )

    # #709: my notices (the legacy bell's), and Mark read.
    get("/account/notices", Platform.AccountNoticeController, :index)
    post("/account/notices/:notice_id/read", Platform.AccountNoticeController, :read)

    scope "/missions/:mission_id" do
      pipe_through(:console_mission)

      get("/", Platform.MissionController, :show)

      # -- Ops (owner: api-ops). Contracts: docs/apogee/api/ops.md
      get("/fleet", Fleet.FleetController, :show)
      get("/fleet/layout", Fleet.FleetController, :layout)
      get("/fleet/ids", Fleet.FleetController, :ids)
      get("/fleet/spacecraft/:spacecraft_id", Fleet.FleetController, :show_one)
      get("/alarms", Telemetry.AlarmController, :index)
      # #1211: protocol anomalies, the relay refusals among them (owner: api-ops).
      get("/protocol-anomalies", Telemetry.ProtocolAnomalyController, :index)
      get("/protocol-anomalies/summary", Telemetry.ProtocolAnomalyController, :summary)

      get(
        "/protocol-anomalies/open-refusals",
        Telemetry.ProtocolAnomalyController,
        :open_refusals
      )

      get("/telemetry/points", Telemetry.TelemetryPointController, :index)
      # #698: telemetry from a ground station, transport, link, pass or source endpoint.
      get("/telemetry/sources", Telemetry.SourceTelemetryController, :index)

      get(
        "/telemetry/sources/:kind/:source_id/points",
        Telemetry.SourceTelemetryController,
        :points
      )

      get(
        "/telemetry/sources/:kind/:source_id/points/:observable_id/history",
        Telemetry.SourceTelemetryController,
        :history
      )

      # Compose B2 "Now" (owner: api): latest values for a few points across many spacecraft.
      post("/telemetry/latest", Telemetry.TelemetryLatestController, :latest)
      get("/telemetry/points/:point_id/history", Telemetry.PointController, :history)
      # QA-2411: the same window for up to 50 spacecraft in one read (the sister sparks).
      get("/telemetry/points/:point_id/histories", Telemetry.PointController, :histories)
      # #695: a point's raw observations, keyset-paged (owner: telemetry).
      get("/telemetry/points/:point_id/observations", Telemetry.ObservationController, :index)
      # §11c(D) D1 (owner: api): one sample for Investigate's Sample aside.
      get("/telemetry/samples/:sample_id", Workspace.TelemetrySampleController, :show)
      get("/limits/points/:point_id/intervals", Telemetry.PointController, :limit_intervals)
      get("/action-queue", Attention.ActionQueueController, :show)
      get("/counts", Workspace.OpsCountsController, :show)
      # #780: development ingest, mounted in dev and test only (compiled out of prod).
      DevIngestRoutes.mount(@dev_ingest_routes)
      # Dashboards (owner: api-ops). Contract: docs/apogee/api/dashboards.md
      get("/dashboards", Workspace.DashboardDirectoryController, :index)
      post("/dashboards", Workspace.DashboardDirectoryController, :create)
      # QA-2316: the spacecraft a dashboard can be scoped to, searched and paged (no fleet cap).
      get("/dashboards/scope-spacecraft", Workspace.DashboardController, :scope_spacecraft)
      get("/dashboards/:dashboard_id", Workspace.DashboardController, :show)
      put("/dashboards/:dashboard_id/star", Workspace.DashboardDirectoryController, :star)
      delete("/dashboards/:dashboard_id/star", Workspace.DashboardDirectoryController, :unstar)
      post("/dashboards/:dashboard_id/views", Workspace.DashboardDirectoryController, :view)
      post("/dashboards/:dashboard_id/archive", Workspace.DashboardDirectoryController, :archive)
      post("/dashboards/:dashboard_id/restore", Workspace.DashboardDirectoryController, :restore)

      post(
        "/dashboards/:dashboard_id/duplicate",
        Workspace.DashboardDirectoryController,
        :duplicate
      )

      # Dashboard editing D7-D13 (owner: api): stateless, the browser keeps the commands.
      post("/dashboards/:dashboard_id/preview", Workspace.DashboardAuthoringController, :preview)

      post(
        "/dashboards/:dashboard_id/observables",
        Workspace.DashboardAuthoringController,
        :observables
      )

      post("/dashboards/:dashboard_id/save", Workspace.DashboardAuthoringController, :save)
      post("/dashboards/:dashboard_id/rebase", Workspace.DashboardAuthoringController, :rebase)
      post("/dashboards/:dashboard_id/copy", Workspace.DashboardAuthoringController, :copy)
      get("/dashboards/:dashboard_id/versions", Workspace.DashboardAuthoringController, :versions)

      get(
        "/dashboards/:dashboard_id/versions/compare",
        Workspace.DashboardAuthoringController,
        :compare
      )

      post(
        "/dashboards/:dashboard_id/versions/:version/restore",
        Workspace.DashboardAuthoringController,
        :restore
      )

      # Dashboard settings D14-D19 (owner: api).
      get("/dashboards/:dashboard_id/activity", Workspace.DashboardSettingsController, :activity)

      get(
        "/dashboards/:dashboard_id/diagnostics",
        Workspace.DashboardSettingsController,
        :diagnostics
      )

      get("/dashboards/:dashboard_id/export", Workspace.DashboardSettingsController, :export)
      # D20 shared views (owner: api): the link of a share or a snapshot.
      get("/dashboard-shares/:share_id", Workspace.DashboardSharedViewController, :share)
      get("/dashboard-snapshots/:snapshot_id", Workspace.DashboardSharedViewController, :snapshot)
      # D23/D24 playlists (owner: api).
      get("/dashboard-playlists", Workspace.DashboardPlaylistController, :index)
      post("/dashboard-playlists", Workspace.DashboardPlaylistController, :create)
      get("/dashboard-playlists/:playlist_id", Workspace.DashboardPlaylistController, :show)
      patch("/dashboard-playlists/:playlist_id", Workspace.DashboardPlaylistController, :update)
      delete("/dashboard-playlists/:playlist_id", Workspace.DashboardPlaylistController, :delete)
      # D21/D22 library (owner: api).
      get("/dashboard-library", Workspace.DashboardLibraryController, :index)
      post("/dashboard-library", Workspace.DashboardLibraryController, :create)
      get("/dashboard-library/:item_id", Workspace.DashboardLibraryController, :show)
      patch("/dashboard-library/:item_id", Workspace.DashboardLibraryController, :update)
      delete("/dashboard-library/:item_id", Workspace.DashboardLibraryController, :delete)

      post(
        "/dashboard-library/:item_id/versions",
        Workspace.DashboardLibraryController,
        :add_version
      )

      get("/dashboards/:dashboard_id/settings", Workspace.DashboardSharingController, :show)
      patch("/dashboards/:dashboard_id/settings", Workspace.DashboardSharingController, :update)

      post(
        "/dashboards/:dashboard_id/shares",
        Workspace.DashboardSharingController,
        :create_share
      )

      delete(
        "/dashboards/:dashboard_id/shares/:share_id",
        Workspace.DashboardSharingController,
        :revoke_share
      )

      post(
        "/dashboards/:dashboard_id/snapshots",
        Workspace.DashboardSharingController,
        :create_snapshot
      )

      delete(
        "/dashboards/:dashboard_id/snapshots/:snapshot_id",
        Workspace.DashboardSharingController,
        :delete_snapshot
      )

      get("/passes", Contacts.PassController, :index)
      get("/contact-findings", Contacts.ContactFindingsController, :index)
      get("/passes/:id", Contacts.PassController, :show)
      get("/passes/:id/reservation", Contacts.PassReservationController, :show)
      get("/contacts/:contact_id/record", Contacts.ContactRecordController, :show)
      post("/passes/:id/recover-uplink", Contacts.PassController, :recover_uplink)
      post("/passes/:id/release", Contacts.PassController, :release)
      # U55 cancel or end a pass's contact (owner: api). Contract: docs/apogee/api/contacts.md
      post("/passes/:id/cancel-contact", Contacts.PassContactController, :cancel)
      # U65: the model approval gate (owner: api). Contract: docs/apogee/api/setup.md
      get("/mission-model-revisions", Fleet.MissionModelRevisionController, :index)
      get("/mission-model-revisions/:id", Fleet.MissionModelRevisionController, :show)

      post(
        "/mission-model-revisions/:id/comparison",
        Fleet.MissionModelRevisionController,
        :compare
      )

      post("/mission-model-revisions/:id/approve", Fleet.MissionModelRevisionController, :approve)
      post("/mission-model-revisions/:id/reject", Fleet.MissionModelRevisionController, :reject)

      post(
        "/mission-model-revisions/:id/withdraw",
        Fleet.MissionModelRevisionController,
        :withdraw
      )

      post("/passes/:id/end-contact", Contacts.PassContactController, :finish)
      # U46 named release (owner: api). Contract: docs/apogee/api/commanding.md
      post(
        "/contacts/:realized_contact_id/release",
        Contacts.ContactReleaseController,
        :release
      )

      # L15 single bookings (owner: api).
      get("/single-bookings/routes", Contacts.SingleBookingController, :routes)
      post("/single-bookings/search", Contacts.SingleBookingController, :search)
      post("/single-bookings", Contacts.SingleBookingController, :create)

      get(
        "/realized-contacts/:realized_contact_id/runtime",
        Contacts.ContactRuntimeController,
        :runtime
      )

      get(
        "/realized-contacts/:realized_contact_id/paths/:path_id/runtime",
        Contacts.ContactRuntimeController,
        :path_runtime
      )

      get("/commands", Commanding.CommandCatalogController, :index)
      get("/commands/:command_id", Commanding.CommandCatalogController, :show)
      get("/command-policies", Commanding.CommandGroupController, :policies)
      # Compose draft (owner: api). Contract: docs/apogee/api/commanding.md §Compose draft
      get("/command-draft", Commanding.CommandDraftController, :show)
      put("/command-draft", Commanding.CommandDraftController, :update)
      delete("/command-draft", Commanding.CommandDraftController, :delete)
      get("/station-availability", GroundNetwork.StationAvailabilityController, :index)
      get("/pass-review", Contacts.PassReviewController, :summary)
      get("/pass-review/rows", Contacts.PassReviewController, :rows)
      get("/pass-review/daily", Contacts.PassReviewController, :daily)
      get("/station-availability/:station_id", GroundNetwork.StationAvailabilityController, :show)

      get(
        "/station-availability/:station_id/impact",
        GroundNetwork.StationAvailabilityController,
        :impact
      )

      post(
        "/station-availability/:station_id/windows",
        GroundNetwork.StationAvailabilityController,
        :create_window
      )

      post(
        "/station-availability/windows/:window_id/clear",
        GroundNetwork.StationAvailabilityController,
        :clear_window
      )

      post("/command-groups/preflight", Commanding.CommandGroupController, :preflight)
      post("/command-endpoints", Commanding.CommandGroupController, :endpoints)
      get("/command-groups", Commanding.CommandGroupController, :index)
      get("/command-groups/waiting", Commanding.CommandGroupController, :waiting)
      get("/command-groups/awaiting-go", Commanding.CommandGroupController, :awaiting_go)
      post("/command-groups", Commanding.CommandGroupController, :create)
      get("/command-groups/:command_group_id", Commanding.CommandGroupController, :show)

      get(
        "/command-groups/:command_group_id/targets",
        Commanding.CommandGroupController,
        :targets
      )

      get("/command-groups/:command_group_id/events", Commanding.CommandGroupController, :events)

      get(
        "/command-groups/:command_group_id/preflight",
        Commanding.CommandGroupController,
        :review_preflight
      )

      get(
        "/command-groups/:command_group_id/verifier-series",
        Commanding.CommandGroupController,
        :verifier_series
      )

      post(
        "/command-groups/:command_group_id/decision",
        Commanding.CommandGroupController,
        :decision
      )

      post("/command-groups/:command_group_id/abort", Commanding.CommandGroupController, :abort)

      post(
        "/command-groups/:command_group_id/notes",
        Commanding.CommandGroupController,
        :add_note
      )

      post(
        "/command-requests/:command_request_id/cancel",
        Commanding.CommandGroupController,
        :cancel_request
      )

      get(
        "/command-groups/:command_group_id/encodings",
        Commanding.CommandEncodingController,
        :encodings
      )

      get(
        "/command-groups/:command_group_id/briefs",
        Commanding.CommandEncodingController,
        :briefs
      )

      get(
        "/command-requests/:command_request_id/history",
        Commanding.CommandRequestHistoryController,
        :show
      )

      get("/alarm-episodes", Telemetry.AlarmEpisodeController, :index)
      get("/alarm-episodes/:episode_id", Telemetry.AlarmEpisodeController, :show)
      get("/alarm-episodes/:episode_id/events", Telemetry.AlarmEpisodeController, :events)

      post(
        "/alarm-episodes/:episode_id/acknowledge",
        Telemetry.AlarmEpisodeController,
        :acknowledge
      )

      post("/alarm-episodes/:episode_id/assign", Telemetry.AlarmEpisodeController, :assign)
      post("/alarm-episodes/:episode_id/hand-off", Telemetry.AlarmEpisodeController, :hand_off)
      post("/alarm-episodes/:episode_id/notes", Telemetry.AlarmEpisodeController, :add_note)
      # Investigate History (owner: api). Contract: docs/apogee/api/alarms-console.md §History
      get("/alarm-episodes/:episode_id/history", Telemetry.AlarmHistoryController, :episode)

      get(
        "/spacecraft/:spacecraft_id/alarm-episodes",
        Telemetry.AlarmHistoryController,
        :spacecraft
      )

      # QA-9401: the alarm screens' reads once the point is known, in one request (owner: telemetry).
      get(
        "/spacecraft/:spacecraft_id/alarm-context",
        Telemetry.AlarmContextController,
        :show
      )

      # #143: every point of one spacecraft, from both stores (owner: telemetry).
      get(
        "/spacecraft/:spacecraft_id/point-conditions",
        Telemetry.PointConditionController,
        :index
      )

      get("/spacecraft/:spacecraft_id/passes", Workspace.SpacecraftPassesController, :show)
      # L14 provider-change decisions (owner: api), ahead of the generic attention verbs.
      post("/attention/provider_change/:id/approve", Contacts.ProviderChangeController, :approve)
      post("/attention/provider_change/:id/reject", Contacts.ProviderChangeController, :reject)

      post(
        "/attention/provider_change/:id/acknowledge",
        Contacts.ProviderChangeController,
        :acknowledge
      )

      # U37 (#847): one pass's open settlement item, without reading the action queue.
      get("/attention/contact_settlement", Attention.AttentionController, :settlement)
      post("/attention/:source/:id/acknowledge", Attention.AttentionController, :acknowledge)
      post("/attention/:source/:id/resolve", Attention.AttentionController, :resolve)
      post("/attention/:source/:id/retry", Attention.AttentionController, :retry)

      # -- Setup (owner: api). Contracts: docs/apogee/api/setup.md
      get("/spacecraft", Fleet.SpacecraftController, :index)
      # #847: before :spacecraft_id, so "names" isn't read as an id.
      get("/spacecraft/names", Fleet.SpacecraftController, :names)
      get("/spacecraft/:spacecraft_id", Fleet.SpacecraftDetailController, :show)

      # #889 (slice 1 of #732): orbits as SGP4 element sets. Contract: docs/apogee/api/element-sets.md
      post("/element-sets", GroundNetwork.ElementSetController, :bulk)
      get("/spacecraft/:spacecraft_id/element-sets", GroundNetwork.ElementSetController, :index)
      post("/spacecraft/:spacecraft_id/element-sets", GroundNetwork.ElementSetController, :create)

      get(
        "/spacecraft/:spacecraft_id/element-sets/current",
        GroundNetwork.ElementSetController,
        :current
      )

      # #891 (slice 3 of #732): predicted passes. Contract: docs/apogee/api/predicted-passes.md
      get("/predicted-passes", GroundNetwork.PredictedPassController, :index)
      post("/predicted-passes/recompute", GroundNetwork.PredictedPassController, :recompute)

      get(
        "/spacecraft/:spacecraft_id/predicted-passes",
        GroundNetwork.PredictedPassController,
        :spacecraft
      )

      get("/spacecraft/:spacecraft_id/source-endpoints", Fleet.SourceEndpointController, :index)
      post("/spacecraft/:spacecraft_id/source-endpoints", Fleet.SourceEndpointController, :create)
      get("/source-endpoints", Fleet.SourceEndpointController, :index)
      post("/source-endpoints", Fleet.SourceEndpointController, :create)
      get("/source-endpoints/:source_endpoint_id", Fleet.SourceEndpointController, :show)
      get("/spacecraft/:spacecraft_id/routes/:route_id", Fleet.SpacecraftDetailController, :route)
      get("/spacecraft/:spacecraft_id/uplink", Commanding.SpacecraftUplinkController, :show)
      get("/spacecraft/:spacecraft_id/configuration", Fleet.SpacecraftConfigController, :show)

      # (B) a spacecraft's configuration workspace (owner: api). Contract: docs/apogee/api/setup.md
      get(
        "/spacecraft/:spacecraft_id/configuration/workspace",
        Fleet.SpacecraftWorkspaceController,
        :show
      )

      put(
        "/spacecraft/:spacecraft_id/configuration/workspace/draft",
        Fleet.SpacecraftWorkspaceController,
        :save_draft
      )

      post(
        "/spacecraft/:spacecraft_id/configuration/workspace/submit",
        Fleet.SpacecraftWorkspaceController,
        :submit
      )

      get(
        "/spacecraft/:spacecraft_id/configuration/workspace/catalogs/:catalog_revision_id/packets",
        Fleet.SpacecraftWorkspaceController,
        :packets
      )

      # One review of any number of spacecraft (#734). Contract: docs/apogee/api/setup.md
      post("/configuration/reviews", Fleet.SpacecraftWorkspaceController, :reviews)

      # L19 spacecraft-scope apps (owner: api).
      get("/spacecraft/:spacecraft_id/apps", Fleet.SpacecraftAppController, :index)

      post(
        "/spacecraft/:spacecraft_id/apps/:key/install",
        Fleet.SpacecraftAppController,
        :install
      )

      post(
        "/spacecraft/:spacecraft_id/apps/:key/disable",
        Fleet.SpacecraftAppController,
        :disable
      )

      post(
        "/spacecraft/:spacecraft_id/apps/:key/uninstall",
        Fleet.SpacecraftAppController,
        :uninstall
      )

      get("/profiles", Fleet.ProfileController, :index)
      get("/profiles/:profile_id", Fleet.ProfileDetailController, :show)
      get("/profiles/:profile_id/overrides", Fleet.ProfileOverridesController, :index)
      get("/readiness", Fleet.ReadinessController, :show)
      get("/catalog", Models.CatalogController, :index)
      get("/catalog/imports/:import_run_id", Models.CatalogController, :import_run)
      get("/catalog/revisions/:revision_id/rollout", Models.CatalogController, :rollout)
      get("/catalog/revisions/:revision_id/apids", Models.CatalogController, :apids)
      get("/catalog/revisions/:revision_id/systems", Models.CatalogController, :systems)
      # #678: the spacecraft whose saved or active configuration uses the revision, paged.
      get(
        "/catalog/revisions/:revision_id/spacecraft",
        Models.CatalogController,
        :revision_spacecraft
      )

      # L18 source files (owner: api).
      get("/catalog/artifacts/:artifact_id", Models.CatalogController, :artifact)
      post("/catalog/artifacts/:artifact_id/reimport", Models.CatalogController, :reimport)
      get("/catalog/artifacts/:artifact_id/download", Models.CatalogController, :download)
      # L10 activation approvals (owner: api). Contract: docs/apogee/api/activations.md
      get("/activations", Fleet.ActivationRequestController, :index)
      get("/activations/:request_id", Fleet.ActivationRequestController, :show)

      get(
        "/activations/:request_id/configuration-changes",
        Fleet.ActivationRequestController,
        :configuration_change_names
      )

      post("/activations/:request_id/approve", Fleet.ActivationRequestController, :approve)
      post("/activations/:request_id/reject", Fleet.ActivationRequestController, :reject)
      post("/activations/:request_id/resume", Fleet.ActivationRequestController, :resume)
      post("/activations/:request_id/withdraw", Fleet.ActivationRequestController, :withdraw)
      post("/catalog/imports", Models.CatalogImportController, :create)
      get("/catalog/importers", Models.CatalogImportController, :importers)
      get("/ground-stations", GroundNetwork.CommsController, :stations)
      get("/providers", GroundNetwork.CommsController, :providers)
      # L12 mission-provider writes (owner: api-ops).
      get("/providers/options", GroundNetwork.MissionProviderController, :options)
      post("/providers", GroundNetwork.MissionProviderController, :create)
      post("/providers/:provider_id/validate", GroundNetwork.MissionProviderController, :validate)
      post("/providers/:provider_id/sync", GroundNetwork.MissionProviderController, :sync)
      post("/providers/:provider_id/archive", GroundNetwork.MissionProviderController, :archive)

      scope "/providers/:provider_id/delivery-credentials/:binding_id" do
        get("/", GroundNetwork.ProviderDeliveryCredentialController, :show)
        post("/issue", GroundNetwork.ProviderDeliveryCredentialController, :issue)
        post("/rotate", GroundNetwork.ProviderDeliveryCredentialController, :rotate)
        post("/revoke", GroundNetwork.ProviderDeliveryCredentialController, :revoke)
        post("/downgrade", GroundNetwork.ProviderDeliveryCredentialController, :downgrade)
      end

      get(
        "/providers/:provider_id/ephemeris/spacecraft",
        GroundNetwork.ProviderEphemerisController,
        :spacecraft
      )

      get("/transports", GroundNetwork.CommsController, :transports)
      get("/transports/:transport_id", GroundNetwork.CommsController, :transport)
      get("/routing-rules", GroundNetwork.CommsController, :routing_rules)
      get("/routing-rules/groups", GroundNetwork.CommsController, :routing_rule_groups)
      get("/data-sources", DataConnections.DataSourceController, :index)
      # L11 data-source writes (owner: api-ops). Contract: docs/apogee/api/setup.md
      get("/data-sources/options", DataConnections.DataSourceWritesController, :options)
      post("/data-sources", DataConnections.DataSourceWritesController, :create)
      get("/data-sources/:data_source_id", DataConnections.DataSourceWritesController, :show)

      post(
        "/data-sources/:data_source_id/disable",
        DataConnections.DataSourceWritesController,
        :disable
      )

      post(
        "/data-sources/:data_source_id/enable",
        DataConnections.DataSourceWritesController,
        :enable
      )

      post(
        "/data-sources/:data_source_id/probe",
        DataConnections.DataSourceWritesController,
        :probe
      )

      post(
        "/data-sources/:data_source_id/credential",
        DataConnections.DataSourceWritesController,
        :credential
      )

      post(
        "/data-sources/:data_source_id/tsdb/:operation",
        DataConnections.DataSourceWritesController,
        :tsdb
      )

      # #90 / ux U53 (owner: api-ops): the mission's bindings, a platform binding's blast radius
      # and history.
      get("/data-source-bindings", DataConnections.DataSourceBindingsController, :index)

      get(
        "/data-source-bindings/:binding_id/blast-radius",
        DataConnections.DataSourceBindingsController,
        :blast_radius
      )

      get(
        "/data-source-bindings/:binding_id/events",
        DataConnections.DataSourceBindingsController,
        :events
      )

      put(
        "/data-source-bindings/:binding_id",
        DataConnections.DataSourceWritesController,
        :change_binding
      )

      post(
        "/data-source-runs/:job_id/:action",
        DataConnections.DataSourceWritesController,
        :run_action
      )

      get("/settings", Platform.SettingsController, :show)
      put("/settings/:section_key", Platform.SettingsController, :update)
      get("/apps", Fleet.AppController, :index)
      post("/apps/:key/install", Fleet.AppController, :install)
      post("/apps/:key/disable", Fleet.AppController, :disable)
      post("/apps/:key/uninstall", Fleet.AppController, :uninstall)

      # -- Events and scheduling (owner: api, DECISIONS #26). Contracts: ops.md, scheduling.md
      get("/events", Workspace.EventController, :index)
      get("/events/density", Workspace.EventController, :density)
      get("/events/raw-kinds", Workspace.EventController, :raw_kind_list)
      get("/events/:event_id", Workspace.EventController, :show)
      post("/contact-plans/drafts", ContactPlanning.ContactDraftController, :create)
      get("/contact-plans/drafts/:run_id", ContactPlanning.ContactDraftController, :show)

      post(
        "/contact-plans/drafts/:run_id/continue",
        ContactPlanning.ContactDraftController,
        :continue
      )

      get("/contact-plans/repairs/:run_id", ContactPlanning.ContactDraftController, :show_repair)
      post("/contact-plans/:plan_id/repairs", ContactPlanning.ContactDraftController, :repair)
      get("/contact-plans", ContactPlanning.ContactPlanController, :index)
      get("/contact-plans/setup", ContactPlanning.ContactPlanController, :setup)
      get("/contact-plans/demand", ContactPlanning.ContactPlanController, :demand)
      get("/contact-plans/days", ContactPlanning.ContactPlanDaysController, :index)
      get("/contact-plans/current", ContactPlanning.ContactPlanController, :current)
      get("/contact-plans/:plan_id", ContactPlanning.ContactPlanController, :show)
      get("/contact-plans/:plan_id/passes", ContactPlanning.ContactPlanController, :passes)
      get("/contact-plans/:plan_id/history", ContactPlanning.ContactPlanHistoryController, :show)
      post("/contact-plans/:plan_id/versions", ContactPlanning.ContactPlanController, :edit)

      get(
        "/contact-plans/:plan_id/alternatives",
        ContactPlanning.ContactPlanController,
        :alternatives
      )

      post("/contact-plans/:plan_id/submit", ContactPlanning.ContactPlanController, :submit)

      post(
        "/contact-plans/:plan_id/approve",
        ContactPlanning.ContactPlanReviewController,
        :approve
      )

      post("/contact-plans/:plan_id/reject", ContactPlanning.ContactPlanReviewController, :reject)
      get("/contact-planning/policy", ContactPlanning.ContactPlanningController, :policy)
      post("/contact-planning/policy", ContactPlanning.ContactPlanningController, :save_policy)

      post(
        "/contact-planning/policy/:version/decision",
        ContactPlanning.ContactPlanningController,
        :decide_policy
      )

      get("/contact-planning", ContactPlanning.ContactTemplateController, :summary)
      get("/contact-planning/templates", ContactPlanning.ContactTemplateController, :index)
      post("/contact-planning/templates", ContactPlanning.ContactTemplateController, :create)

      post(
        "/contact-planning/templates/preview",
        ContactPlanning.ContactTemplateController,
        :preview
      )

      get(
        "/contact-planning/templates/schema",
        ContactPlanning.ContactTemplateController,
        :schema
      )

      get(
        "/contact-planning/templates/:template_id/supersedes",
        ContactPlanning.ContactTemplateController,
        :supersedes
      )

      get(
        "/contact-planning/requirements/:requirement_id/supersedes",
        ContactPlanning.ContactTemplateController,
        :requirement_supersedes
      )

      get("/contact-planning/requirements", ContactPlanning.ContactRequirementController, :index)

      post(
        "/contact-planning/requirements",
        ContactPlanning.ContactRequirementController,
        :create
      )

      get(
        "/contact-planning/requirements/schema",
        ContactPlanning.ContactRequirementController,
        :schema
      )

      get(
        "/contact-planning/requirements/by-template",
        ContactPlanning.ContactRequirementController,
        :by_template
      )

      get(
        "/contact-planning/requirements/:requirement_id",
        ContactPlanning.ContactRequirementController,
        :show
      )

      post(
        "/contact-planning/requirements/:requirement_id/close",
        ContactPlanning.ContactRequirementController,
        :close
      )

      post(
        "/contact-planning/requirements/:requirement_id/cancel",
        ContactPlanning.ContactRequirementController,
        :cancel
      )

      post(
        "/contact-planning/requirements/:requirement_id",
        ContactPlanning.ContactRequirementController,
        :update
      )

      get(
        "/contact-planning/templates/:template_id",
        ContactPlanning.ContactTemplateController,
        :show
      )

      post(
        "/contact-planning/templates/:template_id",
        ContactPlanning.ContactTemplateController,
        :update
      )

      # L2: template lifecycle (owner: api).
      post(
        "/contact-planning/templates/:template_id/pause",
        ContactPlanning.ContactTemplateController,
        :pause
      )

      post(
        "/contact-planning/templates/:template_id/activate",
        ContactPlanning.ContactTemplateController,
        :activate
      )

      post(
        "/contact-planning/templates/:template_id/close",
        ContactPlanning.ContactTemplateController,
        :close
      )

      # L3: automation grants (owner: api).
      get("/contact-planning/grants", ContactPlanning.ContactGrantController, :index)
      post("/contact-planning/grants", ContactPlanning.ContactGrantController, :create)

      post(
        "/contact-planning/grants/:grant_id/revoke",
        ContactPlanning.ContactGrantController,
        :revoke
      )

      post(
        "/contact-planning/grants/:grant_id/approve",
        ContactPlanning.ContactGrantController,
        :approve
      )

      post(
        "/contact-planning/grants/:grant_id/reject",
        ContactPlanning.ContactGrantController,
        :reject
      )

      post(
        "/contact-planning/grants/:grant_id/narrow",
        ContactPlanning.ContactGrantController,
        :narrow
      )

      post(
        "/contact-planning/grants/:grant_id/resume",
        ContactPlanning.ContactGrantController,
        :resume
      )

      post("/contact-plans/:plan_id/execute", ContactPlanning.ContactPlanController, :execute)

      post(
        "/contact-plans/:plan_id/unconfirmed/:snapshot_id/resolve",
        ContactPlanning.BookingResolutionController,
        :resolve
      )

      # -- Change sets (owner: api). Contract: docs/apogee/api/changes.md
      scope "/config" do
        get("/", Fleet.ConfigController, :show)
        post("/stage", Fleet.ConfigController, :stage)
        post("/preview", Fleet.ConfigController, :preview_ops)
        get("/change-sets/:change_set_id", Fleet.ConfigController, :change_set)
        post("/change-sets/:change_set_id/discard", Fleet.ConfigController, :discard)
        post("/change-sets/:change_set_id/preview", Fleet.ConfigController, :preview_set)
        post("/change-sets/:change_set_id/submit", Fleet.ConfigController, :submit)
        post("/change-sets/:change_set_id/review", Fleet.ConfigController, :review)
        post("/changes/:change_id/withdraw", Fleet.ConfigController, :withdraw)
        post("/ops/:op_id/rebase", Fleet.ConfigController, :rebase)
        get("/rollback", Fleet.ConfigController, :rollback_preview)
        post("/rollback", Fleet.ConfigController, :rollback)
        get("/revisions", Fleet.ConfigController, :revisions)
        get("/revisions/:revision", Fleet.ConfigController, :revision)
        get("/compare", Fleet.ConfigController, :compare)
        get("/kinds/:kind/schema", Fleet.ConfigController, :kind_schema)
        # Comms parity 2: the provider-managed transport form's choices and derived preview.
        get(
          "/kinds/transport/provider-options",
          GroundNetwork.TransportProviderOptionsController,
          :show
        )
      end
    end

    # -- Organization (owner: api). Contracts: docs/apogee/api/setup.md
    scope "/organizations/:organization_id" do
      pipe_through(:console_organization)

      get("/people", Platform.PeopleController, :index)
      post("/invitations", Platform.PeopleController, :invite)
      put("/people/:user_id", Platform.PeopleController, :change_role)
      delete("/people/:user_id", Platform.PeopleController, :remove)
      delete("/invitations/:invitation_id", Platform.PeopleController, :revoke_invitation)
      post("/invitations/:invitation_id/resend", Platform.PeopleController, :resend_invitation)
      get("/service-identities", Platform.PeopleController, :service_identities)
      post("/service-identities", Platform.ServiceIdentityController, :create)

      post(
        "/service-identities/:service_identity_id/rotate",
        Platform.ServiceIdentityController,
        :rotate
      )

      post(
        "/service-identities/:service_identity_id/accountable",
        Platform.ServiceIdentityController,
        :accountable
      )

      delete(
        "/service-identities/:service_identity_id",
        Platform.ServiceIdentityController,
        :revoke
      )

      get("/missions", Platform.OrganizationController, :missions)
      # L4 console mission create (owner: api).
      get("/missions/slug", Platform.OrganizationMissionController, :slug)
      post("/missions", Platform.OrganizationMissionController, :create)
      get("/audit", Platform.OrganizationController, :audit)
      get("/provider-accounts", GroundNetwork.ProviderAccountController, :index)
      post("/provider-accounts/:id/test", GroundNetwork.ProviderAccountController, :test)
      get("/provider-accounts/:id/versions", GroundNetwork.ProviderAccountController, :versions)
      # L13 PA2 detail, grants and credential revoke (owner: api-ops).
      get("/provider-accounts/:id", GroundNetwork.ProviderAccountGrantController, :show)
      post("/provider-accounts/:id/grants", GroundNetwork.ProviderAccountGrantController, :grant)

      post(
        "/provider-accounts/:id/grants/:grant_id/revoke",
        GroundNetwork.ProviderAccountGrantController,
        :revoke_grant
      )

      post(
        "/provider-accounts/:id/credential/revoke",
        GroundNetwork.ProviderAccountGrantController,
        :revoke_credential
      )

      post("/provider-accounts", GroundNetwork.ProviderAccountController, :create)
      put("/provider-accounts/:id", GroundNetwork.ProviderAccountController, :update)
      delete("/provider-accounts/:id", GroundNetwork.ProviderAccountController, :delete)
      get("/provider-adapters/:key/schema", GroundNetwork.ProviderAccountController, :schema)
      get("/settings", Platform.SettingsController, :show)
      put("/settings/:section_key", Platform.SettingsController, :update)
    end

    match(:*, "/*path", NotFoundController, :show)
  end
end
