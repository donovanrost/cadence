# Bugs found during the cleanup

## B3b-1: ingress archive writer orphaned a segment object on every failed flush retry (FIXED in B3b)
`IngressArchive.FileSystem.Writer.flush_mission` took a new segment id on every attempt. A flush
that stored its object and then failed to index it (database error, evidence identity conflict)
left that object unreferenced, and the retry wrote another. Ingress retention only deletes keys it
finds in the index and has no orphan walk, so those files were never removed.
Fix: a failed flush retries under the same segment id (the identical `write_new` is a no-op). If
more evidence was buffered meanwhile, the batch is a different payload: it takes a fresh id and the
failed attempt's never-indexed object is removed. Test:
`ingress_archive/file_system_test.exs` "a flush that stores its object but fails to index keeps
its segment id across retries" (written first; it failed with 3 objects instead of 2).
