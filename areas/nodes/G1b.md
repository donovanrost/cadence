# G1b Ground network → Contacts listeners
Status: DONE
## What changed
- Three behaviours owned by Ground network: `Control.Providers.Contracts.GrantRevocationListener` (`mark_reservations_for_review/2`), `Control.ProviderEvents.Contracts.ReservationListener` (`reconcile_provider_event/2`), `Control.MissionProviders.Contracts.ArchiveListener` (`prepare/3`, `contacts_archived/1`).
- Contacts implements them in `ProviderGrants`, `ProviderEvents`, `ProviderArchiveReservations` (`@behaviour`, `@impl`; no body changes, `ProviderEvents.outcome` now aliases the behaviour's type).
- Callers (`Providers.revoke_account_grant_flagging`, `ProviderEvents.Processor`, `MissionProviders.Archive`) call the registered module at the same position, same process, same transaction, errors unchanged.
- Registered in `apps/cadence/config/config.exs` (root block) and `apps/cadence_control/config/test.exs`; added to `root_config_environments_test.exs` (dev and prod evaluation, "not set only under test") and `root_composition_test.exs`.
- No area-map change (no new feature).
- `git diff --shortstat areas/integration...HEAD`: see final message.
## Area findings
Checker now: 42 cross-area edges, 1 role edge, 1 cycle, 0 unmapped. Removed: Providers -> Contacts.ProviderGrants, ProviderEvents -> Contacts, MissionProviders -> Contacts (all 0 now). Before-count not re-measured on the base (inferred 45 = 42 + 3).
## Behaviour
Bodies of the three Contacts modules untouched; the call is the same function through a config lookup. Existing provider, provider-event, archive and grant tests pass unchanged.
## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN (HEAD 3929a6786 plus the working tree, before this commit).
## Targeted tests
cadence_control 26 files: 198 passed; cadence_reads 8 files: 89; cadence_management 3: 15; cadence_platform 1: 16; cadence 7 files (incl. root composition and config-environments): 61; root two files alone: 11; cadence_web provider grant/archive tests: 33. Cadence_simulator provider files not run.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
DEC-G1b-1.
## Follow-ups / notes for downstream nodes
- E6 moves the three behaviours with Ground network; C1 keeps the config keys.
- `Reads.ProviderEphemerisAttention (ground_network) -> Reads.AttentionIssue (contacts)` remains, a Reads edge outside this node.
