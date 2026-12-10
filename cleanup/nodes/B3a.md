# B3a Record-archive retry parity
Status: DONE (finding: no defect)
## What changed
- Nothing. No code or test changes; no failing test could be written.
## Finding
The two `store_segment_object` bodies differ in shape, not in retry behaviour.
- Ingress (`ingress_archive/filesystem.ex:235`): reads the object first. Same payload: sync the
  directory, `{:ok, key, size}`. Different payload: `{:error, {:archive_segment_identity_collision, path}}`.
  Missing: `DurableFile.write_new`.
- Record archive (`protocol/record_archive/filesystem.ex:213`): calls `DurableFile.write_new` directly.
  `write_new` (`platform/durable_file.ex`) writes a temp file, `File.ln`s it; on `:eexist` it calls
  `verify` (same bytes: `:ok`; different: `{:immutable_file_collision, path}`), and then in `publish`
  runs `sync_directory` on every success path, including the already-exists one.
- Scenario checked: the object is linked, the directory sync (or the caller's ack) fails, the writer
  retries with the same segment id and entries. Record archive: `ln` gives `:eexist`, `verify` passes,
  `sync_directory` runs, `{:ok, key, size}` with the same key and size. That equals ingress. The
  payload is `term_to_binary` of the same term, so it is byte-stable. The poison-isolation path
  (`filesystem/poison_isolation.ex`) retries with the same segment id and relies on this.
- Only visible difference: the collision error tag. Record archive returns
  `{:protocol_archive_segment_write_failed, path, {:immutable_file_collision, path}}`, which
  `record_archive/filesystem_test.exs:~391` asserts on purpose. Ingress returns
  `{:archive_segment_identity_collision, path}`. Both fail closed, and nothing is lost or duplicated.
## Verified not dead (kept)
n/a
## Gate
Not run: no files changed except this report.
## Targeted tests
`mix test record_archive/filesystem_test.exs:391 ingress_archive/filesystem_test.exs`: 6 passed.
The existing record-archive test already stores the same segment twice (idempotent, same key),
and asserts a different-payload collision.
## Out-of-scope edits
None.
## Bugs logged
None.
## Decisions logged
None.
## Follow-ups / notes for downstream nodes
- B3b: the shared store can use the record-archive shape (write_new does the verify and the sync).
  Pick one collision error vocabulary (callers and tests pin the two tags above); the ingress
  read-first step is redundant with `write_new` apart from the error tag.
