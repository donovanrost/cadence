# WB Web by area
Status: DONE

## What changed
- 312 modules moved by `scripts/refactor/move.exs` (manifest `areas/scripts/WB/moves.txt`): every console controller, JSON view, params/helper module and channel handler, plus 130+ test modules, now `CadenceWeb.Console.<Area>.*` (DEC-WB-1). Files live in `lib/cadence_web/console/<area>/` and `test/cadence_web/console/<area>/` (the paths the tool derives; the old `controllers/console` and `channels/console` folders are gone).
- Hand edits after the pure-move commit: router controller references (`Area.XController`, relative to the `CadenceWeb.Console` scope), the two quoted route lines in `DevIngestRoutes`, and fixture/golden `__DIR__` paths in 13 moved tests (one or two directories deeper).
- Stays at `CadenceWeb.Console.*`: `SPAController`, `NotFoundController`, `Access`, `ServiceAccess`, `Capabilities`, `ChannelAccess`, `Problem`, `Shell`, `WireValue`, `WindowParams`, `WindowPageParams`, `DevIngestRoutes`, `Plugs.*`; `HealthController`, `ConsoleSocket` and `CadenceWeb.API.*` are untouched.
- `git diff --shortstat areas/integration...HEAD`: see the final message.

## Controller to area
| Area | Modules |
|---|---|
| Attention | ActionQueueController, ActionQueueJSON, AttentionController |
| Commanding | CommandCatalogController, CommandCatalogJSON, CommandDraftController, CommandEncodingController, CommandGroupController, CommandRequestHistoryController, SpacecraftUplinkController, CommandGroupChannel, CommandGroupJSON, CommandGroupListParams, CommandGroupParams, CommandGroupProblems |
| ContactPlanning | BookingResolutionController, ContactDraftController, ContactGrantController, ContactPlanController, ContactPlanDaysController, ContactPlanHistoryController, ContactPlanReviewController, ContactPlanningController, ContactRequirementController, ContactTemplateController, ContactPlanWrites, PlanDetail, SchedulingRunner |
| Contacts | ContactFindingsController, ContactRecordController, ContactReleaseController, ContactRuntimeController, PassContactController, PassController, PassJSON, PassReservationController, PassReviewController, ProviderChangeController, SingleBookingController, ContactChanges, ContactRuntimeJSON, PassListParams |
| DataConnections | DataSourceBindingsController, DataSourceController, DataSourceWritesController, DataSourceRunError |
| Fleet | ActivationRequestController, AppController, ConfigController, DevIngestController, FleetController, FleetJSON, MissionModelRevisionController, ProfileController, ProfileDetailController, ReadinessController, SourceEndpointController, SpacecraftAppController, SpacecraftConfigController, SpacecraftController, SpacecraftDetailController, SpacecraftWorkspaceController, SpacecraftWorkspaceJSON, SpacecraftWorkspaceWords, ConfigLive, FleetPush, FleetSource, SpacecraftChannel, ApproveRefusals, ConfigJSON, ConfigParams, RestageWords, SourceEndpointParams |
| GroundNetwork | CommsController, ElementSetController, ElementSetJSON, MissionProviderController, PredictedPassController, PredictedPassJSON, ProviderAccountController, ProviderAccountGrantController, ProviderDeliveryCredentialController, ProviderEphemerisController, StationAvailabilityController, TransportProviderOptionsController, StationAvailabilityJSON |
| Models | CatalogController, CatalogImportController |
| Platform | AccountController, AccountInvitationController, AccountNoticeController, AdminController, InvitationLinkController, MissionController, OrganizationController, OrganizationMissionController, PeopleController, ServiceIdentityController, SessionController, SessionJSON, SettingsController, SignInController |
| Telemetry | AlarmController, AlarmEpisodeController, AlarmEpisodeJSON, AlarmHistoryController, AlarmHistoryJSON, AlarmJSON, ObservationController, PointConditionController, PointConditionJSON, PointController, PointJSON, ProtocolAnomalyController, ProtocolAnomalyJSON, SourceTelemetryController, TelemetryLatestController, TelemetryPointController, LimitTransitions |
| Workspace | DashboardAuthoringController, DashboardController, DashboardDirectoryController, DashboardLibraryController, DashboardPlaylistController, DashboardSettingsController, DashboardSharedViewController, DashboardSharingController, EventController, OpsCountsController, SpacecraftPassesController, TelemetrySampleController, DashboardChannel, MissionChannel, DashboardActivity, DashboardDefaults, DashboardDiagnostics, DashboardLibrary, DashboardPlaylists, DashboardReadiness, DashboardRuntime, DashboardSettings, DashboardSettingsDefaults, DashboardSharedViews |

## Area findings
0 cross-area, 0 role, 0 cycles, 0 unmapped before and after.

## Behaviour
`MIX_ENV=test mix phx.routes` saved before and after: 347 routes, and the lines are identical (path, verb, helper, action) once the area segment is removed from the controller name. Web suite 905 of 905 pass, as on the base.

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (credo, workspace.check, architecture 0). `gate all` not run: no frontend or API shape change.

## Targeted tests
Full `cadence_web` suite: 905 passed (it needs `mix db.setup.test` from `apps/cadence` on a fresh partition).

## Out-of-scope edits
Docs the tool rewrote (`docs/apogee/api/contacts.md`, `docs/apogee/domain/group-requests.md`, `docs/authz/domain-call-sites.md`).

## Bugs logged
None.

## Decisions logged
DEC-WB-1.

## Follow-ups / notes for downstream nodes
- Replaying the manifest on a moved base needs the router and `DevIngestRoutes` edits again; the tool cannot see bare aliases under a scope.
- Old test paths survive only in historical `areas/` notes.
