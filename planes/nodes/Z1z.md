# Z1z Close
Status: DONE
## What changed
- Deleted `planes/unsealed_features.txt`, `Architecture.UnsealedFeatures` (the loader) and `planes/scripts/Z1/unsealed.exs` (its counting script).
- `DependencyBoundary`: surface rule unconditional for every plane and Platform feature (Reads never a sink); removed the `unsealed` option, `unsealed_stale` finding, `surface_edges` and the `unsealed_edges`/`unsealed_features` result keys.
- New finding `:composition_reference`: a management, control, data, platform or Reads module referencing a composition module other than `Cadence.RootComposition`. Web and composition sources are exempt.
- Moduledoc mentions: the checker reads compiled references, so a module name in a `@moduledoc` or string is not an edge; nothing special needed (control/data_source_writes.ex and platform/retention.ex mention composition in prose and pass).
- `Report`: summary line keeps `dependency boundaries:` and now ends `0 composition references.` in place of `stale unsealed entries`; the "not yet enforced" line is gone.
- `AGENT_GUIDE.md` rule 3 and `DAG.md` (strict-checker paragraph, Z1z marked DONE) state the final rules. `Layer.composition?/1` unchanged.
- Tests: dependency_boundary_test updated (sealed for all, composition rule for each layer, RootComposition allowed, web exempt, report lines).
## Findings fixed
None needed: the tree already had 0 composition references after Z1c.
## Gate
`planes/gate backend` GREEN. Final line: `Architecture dependency boundaries: 0 wrong-way edges, 0 surface edges, 0 reads write edges, 0 schema internal edges, 0 unclassified modules, 0 raw sql table edges, 0 config inversion edges, 0 composition references.`
Frontend gate not run: this worktree has no `frontend/node_modules`.
## Targeted tests
`test/cadence/platform/architecture` 57 passed; `test/cadence/platform` 510 passed.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
None.
## Follow-ups / notes for downstream nodes
- Z2/Z2b: `docs/decisions/025-three-planes-platform-and-libraries.md` (~line 224) and `docs/architecture/context-dependency-policy.md` (~line 77) still mention `planes/sealed_features.txt` and "776 edges reported as information"; both are stale. Historic DECISIONS.md entries left as written.
- `mix test.reads` does not exist yet (T1 adds the aliases).
