# PF1 Platform infrastructure
Status: DONE
## What changed
- Moved through `planes/scripts/PF1/moves.txt` (then `moves-2.txt`): Repo, DevProfile, Ids, Listing (+Page, un-nested first), Jobs, Notifications, Observability, Persistence, Secrets, Architecture all to `Cadence.Platform.*`; 105 modules, ~1000 files rewritten. `dev/stack` hand-edited (the tool skips extensionless files).
- 4 test files kept bare `Repo` (tool alias collision, bound by DataCase).
- `ephemeris_states.ex`: hoisted alias moved above the module attribute that uses it.
- `config/config.exs`: explicit `telemetry_prefix: [:cadence, :repo]` (Ecto would otherwise emit `[:cadence, :platform, :repo, ...]`).
- Three moved tests/lib files had relative `__DIR__` paths adjusted one level.
-  1006 files changed, 1977 insertions(+), 1825 deletions(-)
## Wrong-way edges fixed
32 removed (PF1 gone from the baseline): RootComposition 22 (now composition), Catalog 3 (literal event names), MissionHealthSampler 7 (now a read).
## Re-homed rows
- `Cadence.RootComposition` (composition) and `Cadence.Reads.MissionHealthSampler` (reads): DEC-PF1-1, DEC-PF1-3. MAP rows edited.
## Gate
`planes/gate backend` GREEN.
## Targeted tests
All of test/cadence/platform, reads/mission_health_sampler, root_composition, jobs, missions, change_set_lanes, ground_networks, contact plan approvals, uplink readiness, semantic_observations, cadence_web observability and request cost: all pass. Not run: the ~230 other test files that only had an alias rewritten.
## Out-of-scope edits
Alias/name rewrites in every caller; `dev/stack`; `config/config.exs`.
## Bugs logged
None.
## Decisions logged
DEC-PF1-1 to DEC-PF1-5.
## Follow-ups / notes for downstream nodes
- Ecto migration modules keep the name `Cadence.Repo.Migrations.*` (harmless).
- Derived-name hazards to check in later moves: Ecto repo telemetry prefix (done), any other config keyed by module-derived atoms.
- Nothing sealed.
