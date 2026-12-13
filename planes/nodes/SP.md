# SP Exact runtime spec
Status: DONE

Design-only node. The design is `planes/nodes/SP-design.md` (commits c3cbc87b0, 3d93132b5), approved with
DEC-ORCH-13.1 to 13.5 in `planes/DECISIONS.md`.

## What changed
- `planes/nodes/SP-design.md`: survey of how data gets configuration, the listener authorization
  push (SP1), the SCID routes push (SP2), tests, file mapping, risks.
- `planes/DAG.md`: SP replaced by SP1 and SP2, mermaid updated, C2, Z1 and Z2 amended.
- `planes/DECISIONS.md`: DEC-ORCH-13.1 to 13.5.
- No code or MAP rows changed.

## Follow-ups / notes for downstream nodes
- SP1 starts after C4 merges; it deletes the D2 baseline entry and `ProviderDeliveryListenerRead`.
- SP1 logs DEC-SP-1 to DEC-SP-6 (design section 8); the contract moduledoc documents the 60 s fail-closed lease.
- Z1: string-table join check and DEC-SP-4 rules. Z2: ADR-025 section 6. C2: seal `Data.ProviderAdapters`.
