# Plane split: decisions

Format in AGENT_GUIDE.md. DEC-ORCH-n entries are the orchestrator's.

## DEC-ORCH-1: Pure shared code goes to packages (user, 2026-12-12)
- 96 of the 98 files classified `shared` are pure (no Repo, processes, ETS or schemas) and are used by both management and data. They become pure packages under `packages/` (nodes L1, L2) instead of being assigned to one plane or to platform.

## DEC-ORCH-2: Nothing launches until the user says go (user, 2026-12-12)
- Other agents were still finishing work on the laptop.

## DEC-ORCH-3: Stage 2 and per-layer suites join the DAG (user, 2026-12-12)
- Added T1 (per-layer test aliases and boot isolation, before MS2) and stage 2: S0 design, DB per-layer Postgres schemas and squashed migrations, then the app extractions AP, AD, AM, AC, AR and the AZ wrap-up, ending at MS3.
- Stage 1 still ends at MS2, where the user may choose to land it before stage 2 starts.

## DEC-ORCH-4: Not in this run (user, 2026-12-12)
- Retiring one of the two limit systems (ground limits vs semantic monitoring): the user hasn't decided which survives. If it's picked up later, start with a design node that compares them.
- One binding-set storage form: the user prefers membership only (a compression refusal becomes a validation error), but it isn't scheduled here.
- The console lane (feature boundaries with 93 deep imports, the `now/` cycle, the three API files near 400 lines), the shared archive writer, and the ADR-016 rewrite.
- A node that touches these areas moves them as they are and doesn't redesign them.
