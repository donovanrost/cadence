# BS Boundary spike
Status: DONE

- Design and evidence: `areas/nodes/BS-design.md`. Spike code: branch `areas/BS-spike` (head `2995762dc`, not merged, kept), scripts and probes in `areas/spike/` on that branch.
- Recommendation, accepted 12-15: keep the checker, no Boundary. AZ turns `--areas-strict` on.
- Boundary reported the identical 82 Fleet and Contacts area edges as the checker, after `aliases: true` and declaring Platform-area plane features.
- It found no cross-area edge the checker misses; extras were 48 same-layer sealing pairs and 264 legal feature cycles.
- It cannot express roles, the runtime plug-in exemption or the Reads schema carve-out.
- Cross-app sealing is silently off when more than one app runs the compiler; it works only with the compiler gated to the app being compiled.
- Cost: +18% CPU on a forced compile, +1.2 to 3 s wall on every compile, no-op included; the checker takes about 18 s once per gate.
- AZ: strict areas, surface rule applied across areas, same-area sibling-internal references counted informationally (not blocking).
- Ledger: DEC-BS-1 in `areas/DECISIONS.md`. Nothing else on this branch changed.
