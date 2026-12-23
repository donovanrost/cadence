import {
  decoders as d,
  type MissionId,
  type ApiResult,
  type Page,
  requestPageMeta,
} from "@/api/index.ts";
import type { MemberStage } from "./list.ts";
import { groupsBase } from "./submit.ts";
import type { GroupTarget, EventKind, GroupEvent } from "../show.ts";
import { targetReader, eventReader } from "./targetsEvents.ts";

/**
 * #795 (commanding.md "Paged targets and events"): a group's targets and events a page at a time,
 * so a group of thousands of targets is never read whole. Cursors are opaque and belong to their
 * group and list; `meta.total` counts what the filters keep.
 */

/** The server's most per page: targets 500, events 200. */
export const TARGETS_PAGE = 100;

export const EVENTS_PAGE = 50;

const totalReader = d.object({ total: d.integer });

export type PageTotal = Readonly<{ total: number }>;

export type TargetsKey = Readonly<{
  missionId: MissionId;
  groupId: string;
  /** Target stages to keep (the target's own); empty keeps every stage. */
  stages?: readonly MemberStage[];
  /** A case-insensitive substring of the name or spacecraft id (at most 100 characters). */
  q?: string;
  /** Needs you's targets: failed or uncertain, or held behind a release of unknown outcome. */
  needsYou?: boolean;
  /** #1064: the targets with no name, the ones the GO check counts. */
  unnamed?: boolean;
  limit?: number;
}>;

const base = (missionId: MissionId, groupId: string) =>
  `${groupsBase(missionId)}/${encodeURIComponent(groupId)}`;

export async function fetchTargetsPage(
  key: TargetsKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<GroupTarget, PageTotal>>> {
  const params = new URLSearchParams({ limit: String(key.limit ?? TARGETS_PAGE) });
  if (key.stages?.length) params.set("stage", key.stages.join(","));
  if (key.q) params.set("q", key.q.slice(0, 100));
  if (key.needsYou) params.set("needs_you", "true");
  if (key.unnamed) params.set("unnamed", "true");
  if (cursor !== null) params.set("cursor", cursor);
  const r = await requestPageMeta(
    `${base(key.missionId, key.groupId)}/targets?${params.toString()}`,
    // bound: the targets page limit, at most 500 (apps/cadence_commanding/lib/cadence/commanding/command_group_views/page.ex:31)
    d.object({ targets: d.array(targetReader, 500) }),
    totalReader,
    { signal },
  );
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.value.targets, next: r.value.nextCursor, meta: r.value.meta },
  };
}

export type EventsKey = Readonly<{
  missionId: MissionId;
  groupId: string;
  /** Event kinds to keep; empty keeps every kind. */
  kinds?: readonly EventKind[];
  limit?: number;
}>;

/** A page of events: the first page is the latest; the cursor reads back to older ones. */
export async function fetchEventsPage(
  key: EventsKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<GroupEvent, PageTotal>>> {
  const params = new URLSearchParams({ limit: String(key.limit ?? EVENTS_PAGE) });
  if (key.kinds?.length) params.set("kind", key.kinds.join(","));
  if (cursor !== null) params.set("cursor", cursor);
  const r = await requestPageMeta(
    `${base(key.missionId, key.groupId)}/events?${params.toString()}`,
    // bound: the events page limit, at most 200 (apps/cadence_commanding/lib/cadence/commanding/command_group_views/page.ex:33)
    d.object({ events: d.array(eventReader, 200) }),
    totalReader,
    { signal },
  );
  if (!r.ok) return r;
  return {
    ok: true,
    value: { items: r.value.value.events, next: r.value.nextCursor, meta: r.value.meta },
  };
}
