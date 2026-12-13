# L2c Capabilities package
Status: DONE
## What changed
- **Re-verification** (`NODE=L2c` with L2a's `verify_homes.exs` on the compiled graph): 11 rows are referenced from two or more layers (BindingRule, BindingSet, BindingSetMembership, CapabilityInstance, DefinitionRegistry, Descriptor, ValidationContext, TelemetryBinding, PacketInputDefinition and others). The other rows are referenced from one layer plus the package: `SelectorMatch` and `SelectorScope` only from `Selector`; `CapabilityConfig` and `Selector` from management; the five `Definitions.*` and `TransportExtensions.UplinkGateway.Configuration` from data and `DefinitionRegistry`/`Descriptor`. They are the closure of multi-layer modules (Descriptor, DefinitionRegistry, BindingSet), so a split would put half of a type family in a plane. No row re-homed.
- **Rename** (`planes/scripts/L2c/moves.txt`, exact rules, 19 rules, 23 modules with derived tests, 153 files rewritten, 0 collisions): `ApplicationDispatch.*` and `Catalog.TelemetryBinding` -> `Cadence.Capability.Dispatch.*`; `Capabilities.{DefinitionRegistry,Descriptor,ValidationContext}` -> `Cadence.Capability.*`; `Capabilities.Definitions.*` -> `Cadence.Capability.Definitions.*`; `TransportExtensions.UplinkGateway.Configuration` and `Applications.PacketInputDefinition` -> `Cadence.Capability.*`.
- **Relocation** (`planes/scripts/L2c/relocate.sh`, `git mv`): 19 lib files and 2 test files (`packet_input_definition_test`, `uplink_gateway/configuration_test`) into `packages/cadence_capabilities`; the 19 MAP rows dropped; `lib/.gitkeep` deleted.
- `definition_registry_test` and `dispatch/telemetry_binding_test` stay in `apps/cadence` (they follow their module names to `test/cadence/capability/`); the first needs `Capabilities.Registry` (data), per L1 section 5.
- No reference into `apps/` needed cutting: the package already compiled against `cadence_boundary` and `cadence_catalog` only. LibraryPurity reports 0.
- `git diff --shortstat planes/integration...HEAD`: see the final message.
## Wrong-way edges fixed
None owned (the `-> Ids` edges went in L2a).
## Re-homed rows
None.
## Gate
`planes/gate backend`: GREEN (format, compile --force -W, credo --strict, workspace/extensions/architecture checks with 0 new edges, test files compile in all apps and packages).
## Targeted tests
- `packages/cadence_capabilities`: 7 passed.
- `apps/cadence`: 50 test files matching capabilit|dispatch|binding|application|governance|packet_input|managed (governance, application installation, managed application runtime, binding sets, reads): 235 passed, 0 failed (run in chunks of 12 files; one 50-file command line reported "did not match" for every path, cause not investigated).
## Out-of-scope edits
None beyond module-name rewrites in callers.
## Bugs logged
None.
## Decisions logged
None.
## Follow-ups / notes for downstream nodes
- `Cadence.Capabilities.*` (Registry, etc.) stays in the app next to the package's `Cadence.Capability.*`; the D1/M2 rename ends the confusion.
