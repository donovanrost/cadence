# B3b Shared archive segment store
Status: DONE (steps 0-7 and bug B3b-1; B3b2 not started, by decision)
## What changed
Implemented as designed (DEC-ORCH-5). Commits, in order:
1. characterization tests (stats key sets, ingress collision and idempotent retry);
2. `filesystem` -> `file_system` in both trees (`cleanup/scripts/B3b/rename_file_system.sh`);
3. `Platform.SegmentArchive.{Segment,Identity,Timestamp,Metadata,Metrics,FlushTimer}` with unit
   tests; both `FileSystem` modules, `Index` and `PoisonIsolation` use them; unprefixed
   `archive_segment_*` tags, 2 pinned tests updated;
4. bug B3b-1 (below), test first;
5. both writers use `Metrics` and `FlushTimer`; record's `merge_stats` is `Metrics.merge/1`;
6. both retention rules use `Segment.remove_many`;
7. ingress retention prunes emptied day directories (own commit, test first);
8. `IngressArchive.ScopeFilter` for the filters ingress's two backends shared;
9. docs and DECISIONS (DEC-B3b-1).

**Shortstat** (`git diff --shortstat cleanup/integration...HEAD`): 32 files changed, 1207
insertions, 519 deletions. `apps/cadence/lib` alone: 17 files, 549 insertions, 510 deletions.
That is a net increase, unlike the design's estimate (about -110): the six shared modules and
their moduledocs and specs are about 400 lines, and the writers kept their own state handling.
The duplicates are gone, but the size win the design hoped for is in B3b2, not here.

**Deviations from the design:** none in the shared API except `Metrics.flushed/6` takes the batch
count, `Segment.remove_many/4` takes `prune_directories:`, and `Metrics.ensure/1` is public.
`Metadata.match?` is used by both; `Timestamp.microsecond/1` shifts to UTC first.

## Design

### 0. Reading, in one paragraph
Both archives are in the `telemetry` context and the `data` plane (`plane_boundary.ex`,
`context_boundary.ex`). The architecture check is green at the base (0 findings). `platform/` is
the `platform` plane and context; `telemetry -> platform` and `data -> platform` are allowed, and
`platform -> platform` only. So shared code in `lib/cadence/platform/segment_archive/` may be used
by both archives and may not call either, nor `Cadence.Replay.Scope` (telemetry). `DurableFile`
already lives in `platform/` and both archives call it. Modules handed over as data (a
`flusher:` module in config) make no compile-time edge, so a platform behaviour can be
implemented by archive modules without breaking the check.

The two trees are not equally evolved. `record_archive` has the newer writer (#688: one process per
mission partition, group commit, retained segment id, backpressure, idle exit, quarantine).
`ingress_archive` has the older single-GenServer writer. The shared *store* (object I/O, ids,
codecs, stats) is easy and safe. Sharing the *writer* changes the ingress writer's behaviour, so I
split it out (section 8, B3b2).

### 1. Inventory
The DAG says 23 shared names. A def/defp-name scan of both trees finds 35 (the extra are
callbacks and row-schema functions). Grouped by what they are:

**Same job, same or near-same body (shared):**

| name(s) | ingress | record | verdict |
|---|---|---|---|
| `store_segment_object` | reads object first; same bytes: `sync_directory`, ok; other bytes: `{:archive_segment_identity_collision, p}`; missing: `write_new` (errors `{:archive_segment_write_failed,p,r}`) | `write_new` only (errors `{:protocol_archive_segment_write_failed,p,r}`) | Record shape is correct and more general (B3a: `write_new` already verifies and syncs the dir on `:eexist`). Payload and key layout identical: `<mission>/<YYYY-MM-DD>/<segment_id>.bin`, `term_to_binary(%{version: 1, entries: e}, compressed: 6)`. The only per-archive input is the entry list (ingress encodes `RawEvidence` first) and where the date comes from. |
| `load_segment_object` | identical `with` chain; tags `archive_segment_{read,decode}_failed`; then maps entries through `decode_raw_evidence` | same chain; tags `protocol_archive_segment_*`; returns the raw entry maps | Identical apart from tags. Shared returns the entry maps; ingress decodes after. |
| `new_segment_id` | `Ids.new("ingress_segment")` | `Ids.new("protocol_segment")` | Identical but for the prefix. Prefix stays per archive (ids appear in object keys). |
| `encode_datetime` | `nil` / `DateTime.to_iso8601` | identical | Identical. |
| `decode_datetime` | raises `"invalid archive datetime ..."` | raises `"invalid protocol archive datetime ..."` | Identical but the message. Shared uses the neutral text. Nothing matches the text. |
| `normalize_datetime` (ingress) / `usec` (record index) | `to_naive`, microsecond precision 6, `from_naive!("Etc/UTC")` | sets precision 6, keeps zone | Same result for UTC (every real input: `from_iso8601` and clocks give UTC). For a non-UTC value ingress relabels wall time as UTC (wrong), record keeps the zone. Shared: shift to `Etc/UTC` first, then precision 6. Correct for both, no change for UTC. |
| `zero_metrics`, `ensure_metrics` | 8 counters | same plus `batches_flushed` | Superset wins. Ingress stats keep omitting the batches keys (section 4). |
| `build_stats` | 15 keys (`processing?` from timer map, `backpressured?: false`) | 17 keys (`+batches_flushed`, `avg_batches_per_flush`; `backpressured?` = retries > 0) | Same formulas (`oldest_buffered_age_ms`, `avg_*`). Shared builds the core 15; record adds its two. |
| `average` / `ratio` | `total / count`, `0.0` on 0 | same | Identical. |
| `merge_stats` | only in record | | Moves to shared (`Metrics.merge/1`); ingress would use it only after B3b2. |
| `schedule_flush`/`schedule`, `cancel_flush_timer`/`cancel_timer`, `reschedule_flush`/`reschedule` | timer plus `flush_ref` stored per mission | same, stored once per partition | Same mechanism (`Process.send_after` with a fresh ref, stale refs ignored). Differ only in the message shape. |
| `matches_metadata_scope?` | takes `%RawEvidence{}`, tolerates `nil` metadata | takes entry map, `Map.get(entry,"metadata",%{})` | Same predicate (`to_string(key)` or raw key). Ingress is the more general (nil-safe). Shared `Metadata.match?(metadata, match)`. |
| `remove_files` (retention) | `File.rm`, `enoent` fine, warning on other errors | same, plus removes emptied day directories | Record is a superset. Message prefix differs (`ingress archive retention` / `protocol archive retention`), becomes a `label` argument. |
| `naive` (retention) | `shift_zone!("Etc/UTC") \|> to_naive` | identical | Identical (record also has `date/1`). |
| segment-present check | `archived_evidence_ids?`: `File.regular?(base/key)` if `base_path` given else true | `segment_present?`: same | Identical logic under two names. |
| remove an unindexed object | (none; leaks, see bugs) | `remove_object` (poison) and `drop_unreferenced_object` (index) | One `Segment.remove/2`. |
| instance id encoding | `encode_instance_id`: `Base.url_encode64(id, padding: false)`, joined with `":"` | `instance_archive_backend`: same | Identical encoding. `archive_backend/1` itself differs (below). |
| `repo/1` | `Keyword.get(opts,:repo,Repo)` | identical | One-liner; left in place (a module for it costs more than it saves). |
| `configured_backend_opts` | `Application.get_env(:cadence, :ingress_archive, [])` | same with `:protocol_record_archive` and `Keyword.delete(:module)` | Different keys; stays per archive. |

**Same name, different job (stay separate):** `archive_backend/1` (rules differ, see 7.8),
`persist_segment` (ingress: one row per evidence; record: delegates to `Index`, summary + identity
rows), `maybe_limit_scope` (ingress/postgres: query `limit`; record has none), `enabled?`,
`name`, `initial_cursor`, `sweep_chunk`, `base_path` (retention rules; each rule is the archive's
own), `child_spec`, `flush`, `reset`, `stats`, `reset_stats`, `start_link`, `init`, `handle_*`,
`enqueue*` (backend-callback and GenServer functions; the writer part is section 8), `changeset`,
`all_fields`, `domain_attrs` (row schemas).

**Archive-specific, no counterpart:** ingress `persist_batch`/`Batch`/`Receipt`, `received_bytes`,
`content_hash`; record `build_entries`, `decode_record`, `in_scope?`, `digest`,
`Index` (summary and identity rows, #88 identity-conflict check), `PoisonIsolation`, `Quarantine`
and its retention, `AnomalyRetention`, `fetch_packet_origins`.

**Duplicate inside the ingress tree (not cross-tree):** the seven `maybe_filter_*` query builders
and `order_raw_evidences_by_ids` appear in both `ingress_archive/filesystem.ex` and
`ingress_archive/postgres.ex`. See step 6.

### 2. Where it lives
`lib/cadence/platform/segment_archive/` (module root `Cadence.Platform.SegmentArchive`), next to
`DurableFile`. Plane `platform`, context `platform`. It is DB-free (no `Repo`, no schemas, no
`Scope`), so it can neither reach nor be forbidden by the telemetry context. It uses only
`Cadence.Ids`, `DurableFile`, `Logger` and `:erlang`.
`mix cadence.architecture.check` is expected to stay at 0 findings; the new files classify by the
existing `lib/cadence/platform/` prefix, so no `plane_boundary.ex`/`context_boundary.ex` edit is
needed. The row schemas stay in each archive's `file_system/` (the `DependencyBoundary` ownership
list already names `ingress_archive/file_system/` and `record_archive/file_system/`).

### 3. The shape
Plain modules with explicit arguments, no macros, no `use`. One behaviour, only where the code
differs by design (the writer's flush step, section 8).

```elixir
defmodule Cadence.Platform.SegmentArchive.Segment do
  @type object_key :: binary()
  @type error ::
          {:archive_segment_identity_collision, Path.t()}
          | {:archive_segment_write_failed, Path.t(), term()}
          | {:archive_segment_read_failed, Path.t(), term()}
          | {:archive_segment_decode_failed, Path.t()}

  @spec new_id(prefix :: binary()) :: binary()
  @spec object_key(mission_id :: binary(), Date.t() | DateTime.t(), segment_id :: binary()) ::
          object_key()
  @spec store(Path.t(), mission_id :: binary(), Date.t() | DateTime.t(), segment_id :: binary(),
          entries :: [map()]) :: {:ok, object_key(), non_neg_integer()} | {:error, error()}
  @spec load(Path.t(), object_key()) :: {:ok, [map()]} | {:error, error()}
  @spec remove(Path.t(), object_key()) :: :ok | {:error, File.posix()}   # :enoent is :ok
  @spec present?(Path.t() | nil, object_key()) :: boolean()               # nil base: true
  @spec remove_many(Path.t(), [object_key()], label :: binary(), prune_directories: boolean()) :: :ok
end
```
`store` is `payload = term_to_binary(...)`, `DurableFile.write_new/2`, and maps
`{:immutable_file_collision, p}` to `{:archive_segment_identity_collision, p}` and any other
reason to `{:archive_segment_write_failed, p, reason}`.

```elixir
defmodule Cadence.Platform.SegmentArchive.Identity do
  @spec encode_instance_id(binary()) :: binary()                  # url_encode64, no padding
  @spec scoped_backend(base :: binary(), instance_id :: binary() | nil) :: binary()
end

defmodule Cadence.Platform.SegmentArchive.Timestamp do
  @spec encode(DateTime.t() | nil) :: binary() | nil
  @spec decode!(binary() | nil) :: DateTime.t() | nil             # raises on a bad string
  @spec microsecond(DateTime.t() | nil) :: DateTime.t() | nil     # UTC, precision 6
end

defmodule Cadence.Platform.SegmentArchive.Metadata do
  @spec match?(map() | nil, map() | nil) :: boolean()
end

defmodule Cadence.Platform.SegmentArchive.Metrics do
  @type t :: %{flush_count: ..., flush_failure_count: ..., last_flush_error: binary() | nil,
               last_completed_at: DateTime.t() | nil, flushed_count: ..., batches_flushed: ...,
               segment_count: ..., flush_total_us: ..., flushed_bytes_total: ...}
  @spec new() :: t()
  @spec flushed(t(), count :: non_neg_integer(), batches :: non_neg_integer(),
          bytes :: non_neg_integer(), duration_us :: non_neg_integer(), DateTime.t()) :: t()
  @spec failed(t(), reason :: term()) :: t()
  @spec stats(t(), %{queue_depth: ..., processing?: ..., backpressured?: ...,
          oldest_buffered_age_ms: ...}, batches?: boolean()) :: map()
  @spec merge([map()]) :: map()           # record's merge_stats, for partitioned writers
end

defmodule Cadence.Platform.SegmentArchive.FlushTimer do
  @type t :: {reference(), reference()} | nil
  @spec schedule(delay_ms :: non_neg_integer(), (reference() -> term())) :: t()
  @spec cancel(t()) :: nil
  @spec current?(t(), reference()) :: boolean()
end
```
Callers keep their own message shape (`{:flush, ref}` record; `{:flush_mission, mission, ref}`
ingress) by passing the builder function.

Per-archive modules stay (public functions, names and arities unchanged, so no caller or test
changes beyond section 6): `IngressArchive.FileSystem.{store_segment_object,load_segment_object,new_segment_id}`
and the record equivalents become 3 to 8 line wrappers: encode/decode the archive's payload, call
`Segment`. They stay because `PoisonIsolation`, `Index`, and about a dozen tests call them.

### 4. What stays archive-specific, and how it plugs in
- **Payload codecs.** Ingress `encode_raw_evidence`/`decode_raw_evidence` and `content_hash` stay in
  `IngressArchive.FileSystem`; it calls `Segment.store(base, mission, receipt_date, id, encoded)`
  and decodes `Segment.load`'s maps. Record `build_entries`/`decode_record` stay in
  `RecordArchive.FileSystem`; it passes entries straight through. The store never inspects an
  entry.
- **Index and identity.** `Index`, `SegmentRow`, `IdentityRow`, `EvidenceEntryRow`, `digest`,
  `database_evidence_id`, `index_record_id`, `archive_backend/1`: untouched. These are persisted
  keys.
- **Retention policy.** The four rules (`IngressArchive.Retention`, `RecordArchive.FileSystem.Retention`,
  `Quarantine.Retention`, `AnomalyRetention`) keep their SQL, cursors, config keys and day settings.
  They call `Segment.remove_many/4` and `Timestamp`-style `naive/1` helper (kept local, 1 line) only.
- **Metrics names and stats keys.** No telemetry event or `Observability.Metrics.Catalog` name
  changes: the writers emit none (the catalog's archive metrics come from the consumer and the
  profiler reads `stats/2`). Stats keys: ingress calls `Metrics.stats(m, gauges, batches?: false)`
  and keeps its exact 15 keys; record calls it with `batches?: true` for its 17.
  `IngressArchive.stats()` type is unchanged.
- **Id prefixes**, `@default_flush_count` (ingress 100, record 250), config keys
  (`:ingress_archive`, `:protocol_record_archive`), log labels.

### 5. Directory naming: `file_system/`
Both trees currently have `filesystem.ex` + `filesystem/` and `file_system/`. Module names are
already `...FileSystem`, `DependencyBoundary` (`@context_owned_schemas`) and the row files already
use `file_system/`, and a stale fixture in `dependency_boundary_test.exs` already names
`.../file_system/record_entry_row.ex`. So `file_system/` wins and only the `filesystem*` paths move.

Moves (module names do not change, so no code edit except path strings):
- `ingress_archive/filesystem.ex` -> `file_system.ex`; `filesystem/writer.ex` -> `file_system/writer.ex`
- `record_archive/filesystem.ex` -> `file_system.ex`; `filesystem/{index,poison_isolation,writer}.ex`,
  `filesystem/writer/mission.ex` -> `file_system/...`
- tests: `ingress_archive/filesystem_test.exs`, `filesystem_isolation_test.exs`,
  `protocol/record_archive/filesystem_test.exs` -> `file_system*_test.exs`
- path strings to update: `test/cadence/architecture/dependency_boundary_test.exs:360,363`,
  `docs/how-to/add-an-archive-backend.md:48,50,204,205`,
  `docs/apogee/domain/recovery-from-archive.md:156`. No config, CI, credo or script mentions these
  paths (searched `apps packages config dev scripts docs .github`).

### 6. Error vocabulary
One shape for the whole store (names are the ingress ones; they carry no archive prefix):

| tag | when |
|---|---|
| `{:archive_segment_identity_collision, path}` | the object exists with different bytes (`DurableFile`'s `{:immutable_file_collision, path}` mapped) |
| `{:archive_segment_write_failed, path, reason}` | any other write failure |
| `{:archive_segment_read_failed, path, reason}` | `File.read` failed on load |
| `{:archive_segment_decode_failed, path}` | bytes are not `%{version: 1, entries: list}` |

Everything that pins today's tags (searched `apps packages dev docs config` for all tag names):
- **Production code matching a segment tag: none.** The tags only travel inside `{:error, reason}`
  to `last_flush_error` (`inspect`), the consumer's retry/log path, and `Logger`.
  `PoisonIsolation.persist` treats any `store_segment_object` error as `{:error, reason}`
  transient (`transient_end`), not by tag.
- Tests that must change (2):
  - `test/cadence/protocol/record_archive/filesystem_test.exs:399`:
    `{:protocol_archive_segment_write_failed, _, {:immutable_file_collision, _}}` becomes
    `{:archive_segment_identity_collision, _}`.
  - `test/cadence/persistence/persist_telemetry_ingress_archive_test.exs:89`:
    `{:protocol_archive_segment_write_failed, _, _}` becomes `{:archive_segment_write_failed, _, _}`
    (if that test's failure is a collision the pattern is `{:archive_segment_identity_collision, _}`;
    I will read its setup at implementation time).
- Tests that pin tags I keep as they are: `durable_file_test.exs:22` (`DurableFile` itself, unchanged).
- No ingress test pins any of the four ingress tags (searched).
- Docs: none mention the tags.
Unchanged, still per-archive: `{:archive_evidence_identity_conflict, ids}` (ingress index),
`{:protocol_archive_record_identity_conflict, ids}`, `{:protocol_archive_invalid_entries, ids}`,
`{:protocol_archive_backpressured, mission}`, `{:archive_database_error, msg}` (pinned in
`filesystem_test.exs:235..515`, `index_test.exs:202,230`, `quarantine_test.exs:186`). They are index
or writer errors, not object-store errors, and `PoisonIsolation` classifies by them.

### 7. Behaviour preservation (every drift, what merged does, what is observable)
1. **`store_segment_object`, existing identical object.** Ingress read the file and synced the
   directory; merged calls `write_new`, which writes and fsyncs a temp file, `ln` gives `eexist`,
   `verify` passes, then the directory is synced (B3a). Result `{:ok, key, size}` is the same.
   Observable: one extra temp file write per retry of an already-linked segment (rare path).
2. **Different bytes at the same key.** Ingress `{:archive_segment_identity_collision, p}`; merged
   same. Record changes from `{:protocol_archive_segment_write_failed, p, {:immutable_file_collision, p}}`
   to `{:archive_segment_identity_collision, p}`. **Observable change: record error tag (2 tests).**
3. **Write failures.** Ingress tag unchanged. Record tag loses `protocol_` prefix.
   **Observable change: record error tag.**
4. **Existing object unreadable (EACCES etc.).** Ingress returned `archive_segment_read_failed`
   from its read-first step; merged returns `archive_segment_write_failed` (from `verify`'s read
   error). **Observable change, ingress, a tag on a path no test exercises.**
5. **Load errors.** Ingress tags unchanged; record loses the `protocol_` prefix (read, decode).
   **Observable change: record tag, not pinned by any test.**
6. **Datetime codec.** UTC inputs: byte-identical. Decode raise message: record's text changes.
   Non-UTC `DateTime` given to the ingress index insert is now shifted to UTC instead of relabeled
   (a fix; unreachable with current producers).
7. **Stats/metrics.** Ingress key set unchanged (asserted by a characterization test written first,
   step 0). Record unchanged. `Metrics.merge` is the record's code moved.
8. **`archive_backend/1` is not merged.** Ingress: default `"filesystem"`, `:archive_backend`
   option replaces the base but the instance suffix is still appended, instance id defaults to the
   expanded `base_path` for a named writer, `""` instance is accepted. Record: `:archive_backend`
   must be non-empty and replaces everything (no suffix), no base_path default, `""` instance
   raises. The result is stored in `archive_backend` columns and used in id encodings, so unifying
   it changes persisted keys. Only the encoding of the suffix is shared. Recorded as a follow-up.
9. **Retention `remove_files`.** Ingress gains removal of emptied day directories (record already
   had it). Observable only in directory listings; ingress retention tests assert no directory
   state. Race: a late write into an old day directory could lose its directory between `mkdir_p`
   and the temp file; `write_new` then fails transiently and is retried (record has the same
   exposure). This lands as its own commit (step 5) so it can be dropped; `prune_directories:`
   keeps both exactly as today if the reviewer prefers.
10. **`Metadata.match?`** is nil-safe for both (record's was not for a literal `nil` metadata; its
    entries never carry one, so unchanged in practice).
11. **Ids, object keys, payload bytes, index rows, config keys, public function names/arities:** unchanged.

Net: no observable change for ingress except 4 and 9; record changes only error tags (2 and 3, 5).

### 8. Move plan (commits `[B3b] ...`, each leaves the gate green)
Step 0 is a characterization commit: before moving anything, add to the existing tests (a) a
stats key-set assertion per archive (`Map.keys(stats) |> Enum.sort()` equals today's list) in
`ingress_archive/filesystem_test.exs` and `record_archive/writer_test.exs`, (b) a test that two
different payloads at one key return the collision error from `store_segment_object` in the
ingress test (it has none today), and (c) one that a retry of an identical object returns the same
key and size in the ingress test (ingress has it only via `persist_batch`).

| # | commit | script / how | proof |
|---|---|---|---|
| 0 | characterization tests (above) | edits only | `mix test` the two files, green on today's code |
| 1 | rename `filesystem` to `file_system` in both trees, tests, docs | `cleanup/scripts/B3b/rename_file_system.sh` (`git mv` list from section 5 plus `sed` on the 3 path-string files; fails if any `filesystem` path is left under the two trees) | `mix compile --warnings-as-errors`, `mix cadence.architecture.check`, both archive folders |
| 2 | add `Platform.SegmentArchive.{Segment,Identity,Timestamp,Metadata,Metrics,FlushTimer}` plus unit tests under `test/cadence/platform/segment_archive/` | new files only; unit tests cover store/load/collision/retry/enoent, `Metrics` zero/merge/stats, timer staleness | the new test files; architecture check (0 findings) |
| 3 | both `FileSystem` modules call `Segment`, `Timestamp`, `Metadata`, `Identity`; delete the duplicate bodies; unify error tags; update the 2 tests | hand edit (about 12 functions) | every test in both folders; `persist_telemetry_ingress_archive_test.exs`; `telemetry/instances_test.exs`; `record_archive_test.exs`; `ingress_archive_test.exs` |
| 4 | both writers use `Metrics` and `FlushTimer` (`zero_metrics`, `build_stats`, `ensure_metrics`, `average`, `merge_stats`, the timer trio) | hand edit | writer, filesystem, isolation, quarantine tests; stats key-set tests from step 0 |
| 5 | both retention rules use `Segment.remove_many` (and drop their `remove_files`); ingress prunes empty directories | hand edit | both `retention_test.exs`, `quarantine_retention_test.exs`, `persistence/retention_test.exs` |
| 6 | ingress-internal: `IngressArchive.ScopeFilter` for the 5 `maybe_filter_*` that fs and postgres share, one `order_by_ids` | hand edit | both ingress backends' tests; `replay_test.exs` |
| 7 | `docs/how-to/add-an-archive-backend.md` (shared store section, new paths); `cleanup/DECISIONS.md` entry for the error vocabulary and for not merging `archive_backend/1` | docs | n/a |

Run per step: `cd apps/cadence && mise exec -- mix test test/cadence/ingress_archive test/cadence/protocol/record_archive`
plus the extra files named above. That is about 22 files, so check
`psql -h localhost -d postgres -Atc "select count(*) from pg_stat_activity"` first (guide: wait
above about 70). Then `cleanup/gate backend`.

**Estimated lines (B3b, steps 0 to 7):** about 380 lines deleted from the two trees, about 270
added (shared modules about 210, tests about 60 beyond the moved ones). Net about -110 plus the
duplicate query builders (step 6, about -60 more).

**B3b2 (proposed, needs your approval before I start): share the writer.** The record
`Writer`/`Writer.Mission` (608 lines) is the more developed design. Generalize it into
`Platform.SegmentArchive.Writer` (+ `Partition`), parameterized by a behaviour
`Platform.SegmentArchive.Flusher` implemented by each archive:

```elixir
@callback defaults() :: [flush_interval_ms: ..., flush_count: ...]
@callback flush(config :: map(), mission_id :: binary(), segment_id :: binary(), items :: [term()]) ::
            {:ok, size_bytes :: non_neg_integer()} | {:error, term()} | {:error, term(), dropped :: [term()]}
@callback item_key(term()) :: term()          # to drop quarantined items from the buffer
@callback backpressure_error(mission_id :: binary()) :: term()
@callback log_label() :: binary()
```
Buffered items are opaque to the writer (RawEvidence for ingress, entry maps for record). The record
`Flusher` holds `PoisonIsolation`, `Quarantine` and the announce hook; the ingress one holds
`store` + `persist_segment`. Estimated: ingress writer 433 lines -> about 70 adapter; record
writer/mission 608 -> about 90 adapter; shared writer about 330. Net about -640.
Behaviour changes for the ingress writer that you would be approving:
- One process per mission instead of one for all missions (a slow flush stalls only its mission).
  Writer address is still the `name:` option; `child_spec` is a supervisor, so the pid a test
  stops is now the supervisor (same lifecycle).
- A failed flush **retains its segment id** on retry (today every attempt takes a fresh id).
- Group commit: a `flush` call waits for one flush that covers everything enqueued meanwhile;
  still replies only after the data is durable.
- Idle partitions exit after 60 s.
- Backpressure: record refuses enqueue while a flush is failing. For ingress I would configure it
  **off** to keep today's "accept and retry" behaviour (`backpressured?: false` stays), and
  decide later.
- `normalize_state` (ingress legacy shim for hot-upgrade writer state) is deleted with its test
  `filesystem_test.exs` "stats and flush tolerate legacy writer state without buffer sizes". It
  exists only to read old state shapes; no legacy code is the standing rule. Needs your OK.
- Default flush count 100 (ingress) vs 250 (record) stays per archive via `defaults/0`.
Gate for B3b2: both folders plus `ingress_persistence_projector_test.exs`,
`persist_telemetry_ingress_*_test.exs`, the scale/profile consumers of `stats/2`.

## Verified not dead (kept)
- `IngressArchive.FileSystem` writer path: reached by `Runtime.Persistence.persist_processing_results/3`
  (`archive_raw_evidence?: true`), whose callers are `lib/cadence.ex` and `runtime/ingress.ex`. The
  journal path (`persist_semantic_processing_results`, `IngressArchiveConsumer`) uses `persist_batch`
  and bypasses the writer. I did not establish whether `Runtime.Ingress` is still on a live
  production path; if it is not, the ingress writer is dead code and B3b2 shrinks to a deletion.
  Worth one grep before B3b2.

## Gate
`cleanup/gate backend`: GREEN (14 of 14 steps exit 0, including credo --strict and the
architecture check with 0 new edges). The first run failed credo on one alias-order warning in
`index.ex`; fixed. (The 37 `todo(authz)` design suggestions credo prints are other files' and do
not affect its exit code.)

## Targeted tests
`mix test` on `test/cadence/ingress_archive`, `test/cadence/protocol/record_archive`,
`test/cadence/platform/segment_archive`, `persist_telemetry_ingress_archive_test`,
`persistence/retention_test`, `telemetry/instances_test`, `protocol/record_archive_test`,
`ingress_archive_test`, `replay_test` and `test/cadence/architecture`: 147 passed, 0 failed.
Failing-first: the B3b-1 test failed (3 objects, not 2) and the day-directory test failed (5 of 6
passing) before their fixes.

## Out-of-scope edits
None.

## Bugs logged
B3b-1 in `cleanup/BUGS.md`, FIXED here: ingress `FileSystem.Writer.flush_mission` takes a new segment id on every flush attempt. A flush
  that stores the object and then fails to index it leaves an unreferenced object, and the retry
  writes another. `IngressArchive.Retention` only deletes keys it finds in the index, and has no
  orphan walk (the record archive does), so those files are never removed. Fixed by B3b2 (retained
  segment id), or by a one-line retention orphan sweep.
- `dependency_boundary_test.exs:360-365` fixture names `record_archive/file_system/record_entry_row.ex`
  which does not exist (the real rows are `segment_row.ex`/`identity_row.ex`). Harmless; fixed in
  step 1.

## Decisions logged
DEC-B3b-1 in `cleanup/DECISIONS.md`: the error vocabulary, `archive_backend/1` stays per archive,
the grown-batch rule for the retained ingress segment id, and ingress directory pruning.

## Implementation notes
- The retained ingress segment id is valid only while the buffered batch is unchanged. Ingress has
  no backpressure, so more evidence can arrive between retries; that batch is another payload
  (`write_new` would report a collision under the old id), so it takes a fresh id and the failed
  attempt's never-indexed object is removed.
- The stale fixture named in the design (`record_entry_row.ex` in `dependency_boundary_test.exs`)
  is a deliberately fake path for a negative test; left alone.
- `normalize_state` and its test stay (that belongs to B3b2).

## Follow-ups / notes for downstream nodes
- E4 (param helpers): none from here.
- `:erlang.binary_to_term/1` is called without `:safe` on segment files in both archives. The files
  are Cadence-written, but `[:safe]` costs nothing here (atoms `:version`/`:entries` exist). Not changed.
- Unifying `archive_backend/1` (7.8) would need a data decision; data is disposable, so it can be
  done later if wanted.
- The replay-scope result (`:evidence_not_found` / `:empty_replay_scope` after a fetch) is written
  four times (both fs and both postgres backends, ingress also orders by id). A
  `Cadence.Replay.Scope` helper would remove about 50 lines; not in this design because it moves
  into the replay area.
