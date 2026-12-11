import type { ApiResult, Page } from "@/api/index.ts";
import type { GroupEvent, GroupTarget } from "./show.ts";
import {
  fetchTargetsPage,
  type TargetsKey,
  type PageTotal,
  fetchEventsPage,
  type EventsKey,
} from "./api/index.ts";

/** The most pages a walk reads: max_targets (5,000) at 500 a page, so a runaway cursor ends. */
const MAX_PAGES = 10;

/**
 * Every target of a group, 500 a page (Compose's resend clone needs them all). Bounded by the size
 * guard; a runaway cursor ends in a failure, never a loop.
 */
export async function fetchAllTargets(
  key: Omit<TargetsKey, "limit">,
  signal: AbortSignal,
): Promise<ApiResult<readonly GroupTarget[]>> {
  const out: GroupTarget[] = [];
  let cursor: string | null = null;
  for (let page = 0; page < MAX_PAGES; page += 1) {
    const r: ApiResult<Page<GroupTarget, PageTotal>> = await fetchTargetsPage(
      { ...key, limit: 500 },
      cursor,
      signal,
    );
    if (!r.ok) return r;
    out.push(...r.value.items);
    cursor = r.value.next;
    if (cursor === null) return { ok: true, value: out };
  }
  return {
    ok: false,
    error: { kind: "malformed", message: "the group has more target pages than its size guard" },
  };
}

/** Every event of the given kinds (a few: hold_acknowledged is written once per HOLD at submit). */
export async function fetchAllEvents(
  key: Omit<EventsKey, "limit">,
  signal: AbortSignal,
): Promise<ApiResult<readonly GroupEvent[]>> {
  const out: GroupEvent[] = [];
  let cursor: string | null = null;
  for (let page = 0; page < MAX_PAGES; page += 1) {
    const r: ApiResult<Page<GroupEvent, PageTotal>> = await fetchEventsPage(
      { ...key, limit: 200 },
      cursor,
      signal,
    );
    if (!r.ok) return r;
    out.unshift(...r.value.items);
    cursor = r.value.next;
    if (cursor === null) return { ok: true, value: out };
  }
  return {
    ok: false,
    error: { kind: "malformed", message: "the group has more event pages than expected" },
  };
}
