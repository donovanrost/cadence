# PF2 Tenancy and identity
Status: DONE
## What changed
- Moved through `planes/scripts/PF2/moves.txt`: Accounts, Administration, Auth (incl. `Scope`), Missions, Organizations to `Cadence.Platform.*`; 69 modules (53 MAP rows plus their tests), 531 files rewritten. No alias collisions, no unresolved `Module.concat`; `dev/stack`, `config` and seeds name none of these modules.
- Hand fix after the move: `platform_names_test.exs` walked `lib` with a `__DIR__`-relative path and asserted callers live under `cadence/administration/`; both adjusted one level.
- Cross-feature schema reads removed (see below); `Accounts.PlatformDirectory` lost its organization, mission and service-identity queries.
## Wrong-way edges fixed
Baseline: PF2 owned none, and the move created none: the identity code calls no plane. The dry run listed 7 `schema_internal` edges (cross-feature schema reads), all fixed per DEC-PF2-3 (superseding DEC-PF2-2):
- Directory listings (organizations, members, invitations, missions, service identities): back to one joined statement each, in `Cadence.Reads.PlatformDirectory`.
- The pending-invitation list and the user's organization list: `Cadence.Reads.PendingInvitations`, `Cadence.Reads.UserMemberships`.
- `InvitationTokens.inspect_token`: one keyed `Organizations.fetch_organization/1`.
- `Organizations`, `Missions`, `Auth` gained nothing and kept no function for the directory.
## Re-homed rows
`ConsoleOrganizations`, `ConsoleServiceIdentities`, `PlatformAudit` moved from Platform.Administration to `Reads.Administration` (they feed the directory, DEC-PF2-3); MAP rows set to `reads`. Manifest `planes/scripts/PF2/moves-2.txt`.
## Gate
`planes/gate backend` GREEN (all steps, 0 new edges). Frontend gate not run: no API shape changed.
## Targeted tests
`test/cadence/platform` (422) and 16 cadence_web files on admin, service identities, invitations, session, auth, people, audit, channel access (92): all pass.
## Out-of-scope edits
Alias/name rewrites in every caller; `session_controller` and `account_invitation_controller` call the new Reads; `service_identity_api_test.exs`, `accounts_test.exs`, `organization_invitations_test.exs` and `platform_names_test.exs` call Reads where the function moved (the last also accepts callers under `cadence/reads/administration/`).
## Bugs logged
None.
## Decisions logged
DEC-PF2-1, DEC-PF2-2 (superseded), DEC-PF2-3.
## Follow-ups / notes for downstream nodes
- Nothing sealed: the five features expose structs and schemas to everyone; sealing needs Contracts (Z1).
- `Platform.Architecture.LegacyRowLedger`/`LegacyContext` still hold path prefixes like `lib/cadence/accounts/` (dead for moved files; Z1 deletes the legacy checks).
- `platform/accounts.ex` is 1120 lines (size warning existed before the move).
- `docs/authz/policy-and-access-modules.md` still cites old `apps/cadence/lib/cadence/auth/` paths in prose.
