# CT Contracts purity
Status: DONE
## What changed
- Checker: new finding `:contracts_purity` (`Layer.contracts?/1`, `Layer.contracts_dependency?/2`, `DependencyBoundary.contracts_purity_findings/2`). A `Cadence.<Layer>.<Feature>.Contracts.*` module may reference only Contracts modules, libraries and Platform top modules. Summary line gained `N contracts purity edges` (gate parses it as a count that must be 0). Unit tests incl. failing fixture in `dependency_boundary_test.exs`.
- Moves (`planes/scripts/CT/moves.txt`, 13 rules, three move commits): see Findings.
- Fixes: `Control.Contacts.StartFailures` (record/announce), `Accounts.ActorNames` + `Accounts.actor_names/2`, `Accounts.resolve_actor/2` (21 callers updated), `OperationalEvents.vocabularies/0` and `snapshot/0`, `SegmentArchive.schedule_flush/2` etc.
- `AGENT_GUIDE.md` rule 3 lists the new rule. DEC-CT-1 logged.
- `git diff --shortstat planes/integration...HEAD`: see final message.
## Findings fixed
The rule found 25 edges (23 offending modules). 
- `KnownAtom` (control, management) -> `Contracts.KnownAtom` (11 Contracts users).
- `MissionRuntimeSpec` -> `PartitionKey`, `BindingSetIndex` moved to `Data.Runtime.Contracts`.
- `ApplicationDefinition` -> `ResourceContract`, `SettingsSectionDefinition`, and (found after) `ResourceClaimDefinition` moved to `Applications.Contracts`.
- `AuthoringInput`/`AuthoringWidget` -> `PlacementEditor` moved to `Dashboards.Contracts` (pure form/placement converter; 911 lines, was already over the old size limit).
- `ProviderAuditEntry` -> `References` moved. `Ephemeris.Contracts.Reasons` -> `ProviderError` moved to `Providers.Contracts`.
- `Telemetry.Contracts.OperationalEvents` -> `ObservationIdentityDecisionEvent` (a plain pure struct) moved to `Telemetry.Contracts`.
- `OperationalEvents.Contracts.Event` -> `Registry` moved to `Contracts.Registry`; its config read (`vocabularies/0`, default `snapshot/0`) is now `Platform.OperationalEvents`, which `Event.new/2` calls for its default snapshot.
- `OrganizationInvitation`, `Auth.Contracts.Scope` -> `OrganizationMembership` moved to `Accounts.Contracts`.
- `ActorRef` -> `MemberNames`: `names/2`, `resolve/2` became `Accounts.actor_names/2`, `Accounts.resolve_actor/2` (module `Accounts.ActorNames`); `ActorRef.ids/1` is public. Value, `ref/2`, `document/2` stay.
- `ContactStartFailure` -> `ContactStore`: `record/3`, `announce_started/1` moved to `Control.Contacts.StartFailures`.
- `FlushTimer` removed from `SegmentArchive.Contracts`; `Platform.SegmentArchive.schedule_flush/2`, `cancel_flush/1`, `current_flush?/2` (callers: two Data archive writers).
## Re-homed files
None against the DAG.
## Gate
`planes/gate backend` GREEN; `0 contracts purity edges`. Test-file warnings back at baseline after removing two unused aliases.
## Targeted tests
Moved/changed areas (contacts, runtime contracts, dashboards, applications, provider audit, providers, ephemeris, telemetry contracts, operational events, accounts, segment archive, architecture, ingress/protocol archives, reads, control contact planning/model promotion/activation requests, management provider account/requirements): all green (687 + 1008 + 54 + 18 passed). `cadence_web` test/cadence_web/console 773 passed. `test/cadence/platform` 514 passed (`mix test.platform` is that plus plane tests; run as the directory because a second `mix test` could not share the worktree).
## Out-of-scope edits
`docs/how-to/add-an-archive-backend.md` (FlushTimer mention); `cadence_web` `element_set_json.ex` (ActorRef caller).
## Bugs logged
None.
## Decisions logged
DEC-CT-1.
## Follow-ups / notes for downstream nodes
- The rule is reference-based. Other impurity remains in Contracts: `Application.get_env` in `Accounts.Contracts.InvitationDelivery`, `ContactPlanning.Contracts.ConfirmationWindow`/`OpportunityCapability`, `Commanding.Contracts.CommandPolicy`; `System.*` clocks in `OpportunityCapability`, `CommandQueueEntry`, `Observability.Contracts.AsyncContext`, `ProviderAdapters.Contracts.ListenerStarted`(check). Not fixed (out of the S0 list).
- `test/cadence/platform/accounts/contracts/actor_ref_test.exs` now mostly tests `Accounts.actor_names`; TS may re-home it next to `ActorNames`.
- `Cadence.Platform.Accounts` is 1150 lines with two more `defdelegate`s.
- Move tool reported 2 false "nested module" errors for `registry_test.exs` (nested helper modules); the file moved and compiles.
