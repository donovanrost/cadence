import type { MissionId } from "@/api/index.ts";
import { decoders, request, type ApiResult, type Page } from "@/api";
import { formatCount } from "@/ui";
import {
  configStateReader,
  revisionDetailReader,
  revisionPageReader,
  revisionsReader,
  type ConfigState,
  type RevisionDetail,
  type RevisionEntry,
  type RevisionPage,
  type RevisionSummary,
} from "../shapes.ts";

const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/config`;

/** The staged bar, `CONFIG rN · N STAGED`, and the caller's config capabilities. */
export function fetchConfigState(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<ConfigState>> {
  return request(base(missionId), configStateReader, { signal });
}

export async function fetchRevisions(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<readonly RevisionSummary[]>> {
  const result = await request(`${base(missionId)}/revisions?limit=50`, revisionsReader, {
    signal,
  });
  return result.ok ? { ok: true, value: result.value.revisions } : result;
}

/** What a revision's entry pages carry beside the entries: its summary and how many it holds. */
export type RevisionMeta = Omit<RevisionPage, "entries" | "next_after">;
export type RevisionKey = Readonly<{ missionId: MissionId; revision: number }>;

/** One page of a revision's entries (50 a page), after the position `cursor`. */
export async function fetchRevisionPage(
  key: RevisionKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<RevisionEntry, RevisionMeta>>> {
  const q = new URLSearchParams({ limit: "50" });
  if (cursor !== null) q.set("after", cursor);
  const r = await request(
    `${base(key.missionId)}/revisions/${key.revision}?${q.toString()}`,
    revisionPageReader,
    { signal },
  );
  if (!r.ok) return r;
  const { entries, next_after, ...meta } = r.value;
  return {
    ok: true,
    value: { items: entries, next: next_after === null ? null : String(next_after), meta },
  };
}

/** Field values are raw JSON; show them compactly and exactly. */
/** Display value: thousands separators, the schema unit, and `format: "version"` as v4. */
export function showValue(value: unknown, unit?: string | null, format?: string | null): string {
  if (value === null || value === undefined) return "—";
  if (format === "version" && typeof value === "number") return `v${value}`;
  const text =
    typeof value === "number"
      ? formatCount(value)
      : typeof value === "string"
        ? value
        : JSON.stringify(value);
  return unit && typeof value === "number" ? `${text} ${unit}` : text;
}

type DiffSide = Readonly<{
  before: unknown;
  after: unknown;
  unit?: string | null | undefined;
  format?: string | null | undefined;
  before_label?: string | null | undefined;
  after_label?: string | null | undefined;
  note?: string | null | undefined;
}>;
/** A diff row's old side: the option's words when the server sends them (U83), else the value. */
export const beforeText = (f: DiffSide) => f.before_label ?? showValue(f.before, f.unit, f.format);
/** The new side, with the row's reason in brackets after it (ux U83). */
export const afterText = (f: DiffSide) =>
  `${f.after_label ?? showValue(f.after, f.unit, f.format)}${f.note ? ` (${f.note})` : ""}`;

/**
 * The revisions touching one entity, newest first, each with just that entity's labelled entries
 * (Profile History), 25 a page, below the revision number `cursor`. An unknown kind is 422
 * details.entity_kind.
 */
export async function fetchEntityRevisionsPage(
  key: Readonly<{ missionId: MissionId; kind: string; entityId: string }>,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<RevisionDetail, undefined>>> {
  const q = new URLSearchParams({ entity_kind: key.kind, entity_id: key.entityId, limit: "25" });
  if (cursor !== null) q.set("before", cursor);
  const r = await request(
    `${base(key.missionId)}/revisions?${q.toString()}`,
    decoders.object({
      // bound: limit 1..100 (apps/cadence_web/lib/cadence_web/console/fleet/config_params.ex:69)
      revisions: decoders.array(revisionDetailReader, 100),
      next_before: decoders.nullable(decoders.integer),
    }),
    { signal },
  );
  if (!r.ok) return r;
  const { revisions, next_before } = r.value;
  return {
    ok: true,
    value: {
      items: revisions,
      next: next_before === null ? null : String(next_before),
      meta: undefined,
    },
  };
}
