# Plane split: decisions

Format in AGENT_GUIDE.md. DEC-ORCH-n entries are the orchestrator's.

## DEC-ORCH-1: Pure shared code goes to packages (user, 2026-12-12)
- 96 of the 98 files classified `shared` are pure (no Repo, processes, ETS or schemas) and are used by both management and data. They become pure packages under `packages/` (nodes L1, L2) instead of being assigned to one plane or to platform.

## DEC-ORCH-2: Nothing launches until the user says go (user, 2026-12-12)
- Other agents were still finishing work on the laptop.
