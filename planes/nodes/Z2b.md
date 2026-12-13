# Z2b Docs touch-up
Status: DONE
## What changed
- ADR-025 section 3 and 4: dropped the `MAP.tsv`, `sealed_features.txt` and "776 edges" wording; the surface rule covers every plane and Platform feature, Reads is never a sink (DEC-ORCH-17.2); ports others implement live under `Contracts` (DEC-ORCH-19); new paragraph on the raw-SQL, config-inversion, Reads-writes (four allow-listed Platform entries, verb heuristic limits) and composition rules. Z1 Follow-ups bullet deleted.
- `docs/architecture/context-dependency-policy.md`: same rules; the checker list now matches the checker (dashboard boundary item removed, raw SQL, config inversion, composition added); "transitional pieces" paragraph deleted.
- `management-control-data-plane-target.md`: two criteria flipped to built; "Still open in stage 1" bullet folded into the built bullet.
- `docs/developer-architecture-guide.md`: new "1.1a Running a layer's tests".
- `CLAUDE.md`: per-layer test commands and the architecture check.
## Gate
Not run (documentation only). Links: no link targets changed.
## Follow-ups / notes for downstream nodes
- Stage 2 (AZ) rewrites these paragraphs again (apps, schemas, checker trim).
- `docs/how-to/add-an-archive-backend.md` and `docs/apogee/domain/change-sets.md` still name old test folders (T1 note, not touched).
