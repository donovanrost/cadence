# The move tool

`scripts/refactor/move.exs` renames Elixir modules, moves their files to the paths the new names
imply, and rewrites every reference. The plane split (docs/architecture/plane-split-decisions.md) moved all its code through it, and a
manifest can be replayed on a moved base when a merge conflicts.

```
cd <worktree>
mise exec -- elixir scripts/refactor/move.exs --dry-run <manifest>.txt   # the plan
mise exec -- elixir scripts/refactor/move.exs <manifest>.txt             # do it
mise exec -- elixir scripts/refactor/move_test.exs                                      # self-test
```

Flags: `--dry-run` (print the plan and the summary, change nothing), `--no-format` (skip
`mix format`), `--no-hoist` (skip the alias follow-ups below), `--quiet` (do not print each file move). Run from anywhere inside the worktree;
it works on the git toplevel. It takes about 5 s plus formatting.

## Manifest

One rule per line, `old -> new` (the unicode arrow works too). `#` starts a comment; blank lines
are ignored. Commit it as a manifest file, so it can be replayed.

```
# exact: this module only
Cadence.Runtime.ProcessNamespace -> Cadence.Data.ProcessNamespace

# prefix (`.*` on both sides): the module itself and every module under it
Cadence.Notifications.*          -> Cadence.Platform.Notifications.*
```

- Both sides are exact or both are prefix.
- A rule may end with `@ <app>` (`Cadence.Management.Accountability.* -> Cadence.Platform.Accountability.* @ cadence_platform`).
  The lib files, tests and support files of the modules it moves land under `apps/<app>/` instead of
  the project they came from (the app must exist under `apps/`, or `packages/` when there is no such app; otherwise the run reports an error). Tests derived from
  the rule go to the same app. Without it a file stays in its own project.
- The longest matching rule wins; at equal length an exact rule beats a prefix rule. So a prefix
  rule plus an exact rule for one child splits a namespace.
- An exact rule moves only that module. `Cadence.A.B` exact does not move `Cadence.A.B.C`
  (its own rule decides), but a nested `defmodule C` inside B's file must follow B (see below).
- `<Old>Test -> <New>Test` is derived for every rule, so the module's test module follows it.
  A prefix rule covers tests under the prefix by itself.
- **No chains.** A rule's new name must not be matched by any rule. This is what makes replay a
  no-op: a manifest applied twice finds nothing to do the second time. State final names
  directly (`A -> C`, not `A -> B` then `B -> C`).
- Every rule must match something: a module that exists under the old name, or (already applied)
  one under the new name. Otherwise it is reported as a probable typo.

## What it moves

Inventory: every `defmodule`/`defprotocol` in `apps/*/{lib,test,plane_test}` and
`packages/*/{lib,test,plane_test}`, found by parsing the files. Nested `defmodule`s get their
full name from the enclosing module.

- **lib files** move to `<project>/lib/<Macro.underscore(new name)>.ex`. A file moves with its
  **first top-level module**; other modules in it move along (a note says so).
- **test files** (`test`, `plane_test`) move when their first module's name changes and the file
  is at the conventional path for the old name (`test/cadence/runtime/foo_test.exs` for
  `Cadence.Runtime.FooTest`). Unconventional ones are left and a note says so.
- **`test/support`** files move when they mirror the module path, or are flat
  (`test/support/<last_segment>.ex`, then only the file name follows the last segment).
- `git mv` is used (a plain rename for untracked files). **Never overwrites**: if the target
  exists or two modules map to one path, that file's pair is skipped and reported; references to
  its modules are then left alone too.
- Directories left empty are removed (the `lib`/`test` root itself is kept).
- Files outside `lib`/`test` (migrations in `priv`, config) never move, but their text is
  rewritten. Migration module names under a moved prefix are renamed too, which Ecto does not
  care about (it goes by file version).

## What it rewrites

In every tracked or untracked-not-ignored text file under `apps packages config dev scripts docs
.github` and the repo root, plus `*.md` under `frontend` (extensions: ex exs md tsv txt yml
yaml json sh toml heex eex sql py pkl). Not rewritten (history or the tool itself):
`scripts/refactor/`, `docs/architecture/plane-split-decisions.md`,
`docs/decisions/025-*`.

| Form | Handling |
|---|---|
| `Cadence.Runtime.Foo` anywhere (code, docs, comments, strings, tsv) | rewritten when it is, or is under, a moved module; on word boundaries: `Cadence.RuntimeFoo`, `Other.Cadence.Runtime` are not touched |
| `"Elixir.X"`, `:"Elixir.X"`, `"Elixir.X."` prefixes | the `Elixir.` is kept, the name rewritten |
| `alias A.{B, C}`, multi-line | rewritten; split into several `alias` lines when members land under different parents; a group with comments and moving members is reported |
| `alias X, as: Y` | `X` rewritten, `Y` kept, uses of `Y` untouched |
| Plain `alias A.B` whose last segment changes (`alias Cadence.Runtime` -> `alias Cadence.Data`) | the short name is renamed in code uses (`Runtime.Foo` -> `Data.Foo`), found by parsing, so prose and strings are not touched |
| A use through an alias whose target moved elsewhere (`alias Cadence.P` + `P.Child`, only `Child` moved) | that use is written out in full |
| `Module.concat([Cadence, Notifications, X])` / `Module.concat("Cadence", "X")` / `Module.safe_concat(...)` with literal elements | rewritten in the same style |
| `Module.concat` with a literal prefix that moves and then a dynamic element | **reported**, not rewritten (needs a human) |
| File paths (`apps/cadence/lib/cadence/runtime/a.ex`, and `lib/cadence/runtime/a.ex` when unambiguous) in text | rewritten to the new path |

### The area map

After a non-dry run the tool rekeys `apps/cadence_platform/priv/architecture/area_map.exs`
(or the file named by `--map`): an entry whose feature (`Layer.Feature`) moved whole to one new
feature gets the new key and loses its third element (the target it was waiting for). A feature
moved in part or into several features is reported as a note, and a `:split` entry is an error;
those entries are written by hand. A replay finds nothing to rekey.

### Credo follow-ups (Elixir files only)

A move changes two things credo checks, and the tool handles both:

- **Alias usage.** Credo's `AliasUsage` flags a call through a module of three or more segments
  (`if_nested_deeper_than: 2`). When a name grew from at most two segments to three or more
  (`Cadence.Repo` -> `Cadence.Platform.Repo`), the tool adds `alias Cadence.Platform.Repo` to the
  module that calls it (before the module's first `alias`, or after its `@moduledoc`/`use`/`import`/
  `require` lines) and writes the short name in that module's code. It leaves the call alone, with
  no alias, when the short name is already bound to another module (credo does not flag it then).
  It **reports** (exit 1) when the short name is already used for something else in the file, when
  the name is also used inside a `quote`, or when it finds no place for the alias.
- **Alias order.** Contiguous `alias` blocks that the rewrite touched are re-sorted the way
  credo's `AliasOrder` wants (case-insensitive; groups by first member; single-line group members
  sorted). Blocks the rewrite did not touch are left as they were.

Afterwards `mix format` runs on the changed Elixir files, per mix project (nearest `mix.exs`),
through `mise exec --`.

## Reports and exit status

A summary: rules, modules moved, files moved, files rewritten, alias collisions, unresolved
`Module.concat`, skipped pairs, other errors, notes. Exit status is 1 if there is any error:

- **alias collision**: after the move a file has two different modules under one short name
  (new duplicates only; ones that existed before are ignored), with file and lines;
- a short alias name bound to different modules in one file, where a moved module is involved;
- **unresolved `Module.concat`**; an alias group the tool could not understand;
- a **file collision** (target exists, or two modules to one path): pair skipped;
- a **nested module** renamed apart from its parent (a nested `defmodule` cannot be renamed
  independently; move the parent, or un-nest it by hand first);
- a rule that matches nothing; a file that does not parse; overlapping edits; `mix format` failing.

Notes (exit 0): other modules in a moved file, a module renamed whose file is not at the
conventional path (not moved), files not moved for lack of a conventional path.

## What it does not do

- It does not know which `alias` lines become unused after a move that writes a use out in full;
  `mix compile --warnings-as-errors` will say.
- Hoisting looks at calls (`Name.fun()`) in modules, `defimpl`s and `defprotocol`s; calls in a
  top-level script (`.exs` outside a module) are not hoisted and credo will flag them.
- It rewrites file paths only for files it moved, not directory prefixes.
- Short names without an alias line (`defmodule` nesting in the same file, `use`d imports) are
  not tracked beyond the parse above.
- Dynamic module names (`Module.concat(__MODULE__, x)`, `String.to_existing_atom`) are invisible
  to it.

## The test inventory

`mise exec -- elixir scripts/refactor/tests_of.exs <area>` lists the test files of the layer apps
and the root that no move rule reaches (their first module is neither a feature's module, nor
under it, nor `<module>Test`) and whose most-named feature, from the area map, belongs to `<area>`.
It prints each file with the features it names, then a suggested rule per file
(`<old> -> <Area>.<Feature>.<Name> @ cadence_<area>`) to review and paste into the node's manifest.
It changes nothing. Web and simulator tests are not listed: they do not move, their references are
rewritten by the tool.

## Replaying

`move.exs` on an already-applied manifest changes nothing and exits 0. After a merge conflict,
check out the node's base on the new integration head, run the node's manifest again, then
re-apply the node's non-move commits.

## Keeping a line as it is

The marker is `planes:keep-name` (the name dates from the plane split and stays as the tool's marker).
A line containing `planes:keep-name`, or the line directly under a comment that contains it, is
never rewritten. Use it for a deliberate old-prefix string, such as the
`"Elixir.Cadence.SemanticRuntime."` filter in `Cadence.SemanticRuntime.Terms`, which a replay
would otherwise rewrite (found replaying L2b's manifest onto the L2c/L2d merge, 2026-12-13).
The tool also cannot rewrite module names inside encoded terms (`:erlang.term_to_binary`
goldens): re-encode those by hand.
