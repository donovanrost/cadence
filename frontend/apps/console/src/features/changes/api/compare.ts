import {
  decoders as d,
  type MissionId,
  type ApiResult,
  type Page,
  type Reader,
  request,
} from "@/api/index.ts";
import { configKind, entryOps, field, type RevisionEntry } from "../shapes.ts";

/**
 * The revision numbers (ascending) that touched one entity in the range: grows with history, so a
 * longer list keeps the newest `max` (the entry's own revision is the last), never fails the read.
 */
const newest =
  (max: number): Reader<readonly number[]> =>
  (value, path = "") => {
    if (!Array.isArray(value)) throw new d.DecodeError(path, "array");
    return value.slice(-max).map((n: unknown) => d.integer(n, path));
  };

/** GET /config/compare?from=&to= (Changes.md §4 Compare): the combined diff between two revisions. */
export const compareReader = d.object({
  from: d.integer,
  to: d.integer,
  // bound: limit 1..200, the client asks 50 (apps/cadence_web/lib/cadence_web/console/fleet/config_params.ex:90)
  entries: d.array(
    d.object({
      kind: configKind,
      entity_id: d.nullable(d.token),
      entity_name: d.optional(d.nullable(d.string)),
      op: d.knownText(entryOps),
      /** Revisions in (from, to] that touched this entity. */
      revisions: newest(1000),
      // bound: the union of two documents' paths, 2 x max_document_paths 500 (apps/cadence_fleet/lib/cadence/fleet/change_sets/limits.ex: max_diff_fields)
      fields: d.array(field, 1_000),
    }),
    200,
  ),
  entry_total: d.integer,
  next_after: d.nullable(d.string),
});

export type ComparisonEntry = RevisionEntry & { revisions: readonly number[] };
export type ComparisonMeta = Readonly<{ from: number; to: number; entry_total: number }>;
export type ComparisonKey = Readonly<{ missionId: MissionId; from: number; to: number }>;

/**
 * One page of a comparison (50 entities a page, after the `kind:entity_id` in `cursor`), the
 * entries in the revision entry shape so the revision page's list renders them.
 */
export async function fetchComparisonPage(
  key: ComparisonKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<ComparisonEntry, ComparisonMeta>>> {
  const q = new URLSearchParams({ from: String(key.from), to: String(key.to), limit: "50" });
  if (cursor !== null) q.set("after", cursor);
  const r = await request(
    `/missions/${encodeURIComponent(key.missionId)}/config/compare?${q.toString()}`,
    compareReader,
    { signal },
  );
  if (!r.ok) return r;
  return {
    ok: true,
    value: {
      items: r.value.entries.map((e) => ({
        ...e,
        entity_name: e.entity_name ?? null,
        revision: e.revisions.at(-1) ?? r.value.to,
        paths: e.fields.map((f) => f.path),
      })),
      next: r.value.next_after,
      meta: { from: r.value.from, to: r.value.to, entry_total: r.value.entry_total },
    },
  };
}
