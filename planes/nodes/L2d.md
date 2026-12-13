# L2d Flight types package
Status: DONE
## What changed
- 13 files moved to `packages/cadence_flight_types` as `Cadence.Flight.{Comms.ListenEndpoint, Comms.PeerAddresses, DataSources.{AdapterDefinition, AdapterRegistry, DataBinding, DataBindingEvent, DataBindingInterval, DataSource, ResolvedSourceCredential, SourceCredentialMaterial, SourceCredentialReference}, GroundNetworks.Validation, Ingress.RawEvidence}`. Renamed with the move tool (`planes/scripts/L2d/moves.txt`, 267 files rewritten), then relocated by `planes/scripts/L2d/relocate.sh` (`git mv`, MAP rows dropped, `lib/.gitkeep` deleted), in separate commits.
- Re-verification (`NODE=L2d verify_homes.exs`): every row is referenced from at least two layers (e.g. `Validation` control+management, `DataBindingInterval` data+management+reads, `ListenEndpoint` data+management). No row re-homed.
- `AdapterRegistry`: policy-less arities and `default_policy/0` deleted, no config read; `ExtensionCatalog.adapter_policy/0` builds the policy from `:data_source_adapters` (DEC-L2d-1). Callers (dashboards frame/widget def/adapter selection/data-source registry, source capabilities, control source operations, management writes, reads data-source directory, ExtensionCatalog itself, 3 tests) pass it.
- `GroundNetworks.Validation.sanitize/1` deleted; 22 files (21 lib, 1 test) call `Platform.RedactedJson.sanitize/1` (DEC-L2d-2). `Validation` got a real moduledoc.
- `EffectiveInterval` left in Platform (DEC-L2d-3).
- `git diff --shortstat planes/integration...HEAD`: see final message.
## Wrong-way edges fixed
1 removed from the baseline: `Flight.GroundNetworks.Validation -> Platform.RedactedJson` (the delegate is gone). `LibraryPurity` reports 0; no package module name starts with a layer segment.
## Re-homed rows
None.
## Gate
`planes/gate backend`: green except credo (alias order of the new `RedactedJson` aliases in 8 files), fixed in its own commit and re-checked with `workspace.run -t credo -- --strict`.
## Targeted tests
Listed in the final message of this node run.
## Out-of-scope edits
None beyond callers of the deleted functions.
## Bugs logged
None.
## Decisions logged
DEC-L2d-1 to DEC-L2d-3.
## Follow-ups / notes for downstream nodes
- Management, reads and dashboards read the adapter policy from `ExtensionCatalog` (composition). Control could pass it down instead; not required by the check.
- `cadence_flight_types` has no tests of its own (every type is tested through app tests).
- B0: rename `EffectiveInterval` into reads/dashboards (DEC-L2d-3).
