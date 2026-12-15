# S1b Activation participants: contacts + ground network
Status: DONE

## What changed
- `Control.Contacts.ActivationParticipant`: `after_activation(:committed)` kicks the scheduler on the `:contacts` impact
  (`Configuration.notify_runtime/2` and the `Scheduler` alias are gone; the kick keeps its place before the kinds'
  `after_commit`), and `uses/4` for transport, ground station and spacecraft via new `Control.Contacts.ConfigUses`
  (booked passes, open contacts, reservations, upcoming passes).
- `Management.Comms.ActivationParticipant.uses/4` for transport, station (new `Management.Comms.ConfigUses`: routes,
  profile routes, a station's transports) and `:scid` (new `Management.Comms.ScidSharing`, the old `shared_many`).
- `Control.Commanding.ActivationParticipant.uses/4` for a spacecraft (`commanded`, `waiting_requests`).
- Registry: `ActivationParticipants.listed/2` (the `%{count, items}` shape, max 3 items) shared by the participants; the
  moduledoc lists the use keys per subject.
- Consumers moved to `ActivationParticipants.uses/4`: `Transport`, `GroundStation`, `ArchiveHolds` (busy = reserved or
  commanded; blockers = waiting/booked/earliest, nil when none), `ScidHolds`.
- `Control.Configuration.ScidSharing` is now `ScidSharingView` (viewer visibility only; asks `uses(..., {:scid, _})`).
- Deleted: `ConfigUsers`, `SpacecraftTraffic`, `Comms.Contracts.ConfigUsage`, `Spacecraft.Contracts.SpacecraftTraffic`,
  `Spacecraft.Contracts.ScidSharing`, config keys `:config_users`, `:spacecraft_traffic`, `:scid_sharing` (root config,
  Control `test.exs`).
- Tests: archive_holds, scid_holds, rollback, config_kinds and config_in_use tests use stub participants / the registry
  in place of the old keys; new `contacts/activation_participant_test`.
- `git diff --shortstat areas/integration...HEAD`: see the final message.

## Area findings
Before: 167 cross-area edges, 8 role edges, 1 cycles, 0 unmapped (S1a). After: 160 / 7 / 1 / 0. The edges
`Control.Configuration (fleet) -> contacts`, `-> ground network` and `-> commanding` are 0 (what remains from
Configuration is the telemetry edges, S1c: Data.Alarms 1 file, Data.Limits 2).

## Behaviour
Same holds, refusals and in-use answers: the five-key `uses` shape is guaranteed by the registry; per-subject values are
computed by the same code, split by owner. Same item lists (3 max, name filters), same `except:` handling (routes,
profiles, a station's transports). Query cost: the `uses` call builds one context per participant (ground network:
transports, stations, spacecraft, rules, types; contacts: transports, stations, station index, spacecraft) so transports
and stations are read twice, once per participant; booked reservations and open contacts are now read once per call
instead of once per use key. Spacecraft archive: one endpoint read instead of two, and reservation reads as before.
`ScidSharingView` skips the SCID read when no SCID hold is in the preview (it was a no-op read before).

## Gate
`GATE_BASE=areas/integration scripts/gate backend`: GREEN.

## Targeted tests
cadence_control: archive_holds, management/{spacecraft,configuration,comms,ground_stations}, integration, scheduler,
commanding, activation_generations, new participant test (123 + 98 + 3 passed; the one `command_requests` error log
is an existing test that drops the table). cadence_reads integration/configuration 56, cadence_management
comms/spacecraft/ground_stations 59, cadence_platform architecture 66, cadence_web archive/spacecraft API 14.

## Out-of-scope edits
None.

## Bugs logged
None.

## Decisions logged
None new.

## Follow-ups / notes for downstream nodes
- No move manifest: `ScidSharing` was split, not moved (`ScidSharingView` is a new file; no old name spelled elsewhere).
- Duplicate context reads between the two participants could be trimmed with `want:` if request cost matters.
- S1c: unchanged brief in S1.md.
