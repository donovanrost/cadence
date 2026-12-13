# PF2 Tenancy and identity
Status: DONE
## What changed
- Moved through `planes/scripts/PF2/moves.txt`: Accounts, Administration, Auth (incl. `Scope`), Missions, Organizations to `Cadence.Platform.*`; 69 modules (53 MAP rows plus their tests), 531 files rewritten. No alias collisions, no unresolved `Module.concat`; `dev/stack`, `config` and seeds name none of these modules.
- Hand fix after the move: `platform_names_test.exs` walked `lib` with a `__DIR__`-relative path and asserted callers live under `cadence/administration/`; both adjusted one level.
- Cross-feature schema reads removed (see below); `Accounts.PlatformDirectory` lost its organization, mission and service-identity queries.
## Wrong-way edges fixed
Baseline: PF2 owned none, and the move produced 0 new wrong-way (plane) edges: the identity code calls no plane. Dry-run list before fixing: 7 `schema_internal` edges, all fixed (DEC-PF2-2):
- Accounts / InvitationResponses / InvitationTokens -> OrganizationRow: now `Organizations.summaries/1` or `list_organizations_by_ids/1`.
- PlatformDirectory -> OrganizationRow, MissionRow, ServiceIdentityRow, ServiceAccountableRow: queries re-homed to `Organizations`, `Missions`, `Auth` top modules.
## Re-homed rows
None.
## Gate
`planes/gate backend` GREEN (all steps, 0 new edges). Frontend gate not run: no API shape changed.
## Targeted tests
`test/cadence/platform` (422) and 55 cadence_web test files on auth, session, socket, invitations, service identities, admin organizations/missions/audit (301): all pass.
## Out-of-scope edits
Alias/name rewrites in every caller; `ConsoleOrganizations`, `ConsoleServiceIdentities`, `PlatformAudit` and one cadence_web test (`service_identity_api_test.exs` now calls `Auth.fetch_service_identity_view/2`).
## Bugs logged
None.
## Decisions logged
DEC-PF2-1, DEC-PF2-2.
## Follow-ups / notes for downstream nodes
- Nothing sealed: the five features expose structs and schemas to everyone; sealing needs Contracts (Z1).
- `Platform.Architecture.LegacyRowLedger`/`LegacyContext` still hold path prefixes like `lib/cadence/accounts/` (dead for moved files; Z1 deletes the legacy checks).
- `platform/accounts.ex` is 1120 lines (size warning existed before the move).
- `docs/authz/policy-and-access-modules.md` still cites old `apps/cadence/lib/cadence/auth/` paths in prose.
