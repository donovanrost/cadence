import {
  decoders as d,
  requestPage,
  type ApiResult,
  type Decoded,
  type MissionId,
  type Page,
  type Reader,
} from "@/api/index.ts";
import { passOrContactReader } from "../handStarted.ts";
import { passCountsReader } from "../passList.ts";
import {
  HAND_STARTED_LISTED,
  historyStates,
  type HistoryRow,
  type SelectableState,
} from "./history.ts";

/**
 * Contacts › History's read (#907, contacts.md "History view"): `GET /passes?view=history` over a
 * week, newest first, a page at a time by `meta.next_cursor` (same window and filters on every
 * page). Each row carries its bucket, `history_state`; the first page's `counts` and
 * `history_counts` cover the whole filtered window. The server filters by bucket, spacecraft and
 * station before paging, so the console never re-buckets or cuts anything.
 */
export type HistoryKey = Readonly<{
  missionId: MissionId;
  from: number;
  to: number;
  spacecraftId: string | null;
  station: string | null;
  states: readonly SelectableState[] | null;
}>;

/** A page of rows; a long week is read by Load more, never all at once. */
export const HISTORY_PAGE_LIMIT = 200;

const historyRowReader: Reader<HistoryRow> = (value, path = "") => ({
  ...passOrContactReader(value, path),
  history_state: d.object({ history_state: d.known(historyStates) })(value, path).history_state,
});

/** Every bucket's count over the filtered window: all ten keys, 0 when none. */
const historyCountsReader = d.object({
  requesting: d.integer,
  requested: d.integer,
  confirmed: d.integer,
  in_contact: d.integer,
  ended: d.integer,
  rejected: d.integer,
  unknown: d.integer,
  canceling: d.integer,
  canceled: d.integer,
  not_started: d.integer,
});
export type HistoryCounts = Decoded<typeof historyCountsReader>;

const historyPageReader = d.object({
  // bound: the request sends limit=HISTORY_PAGE_LIMIT, 200, within the 500 maximum (apps/cadence_web/lib/cadence_web/console/window_page_params.ex:6)
  passes: d.array(historyRowReader, HISTORY_PAGE_LIMIT),
  counts: passCountsReader,
  history_counts: historyCountsReader,
});
export type HistoryMeta = Readonly<{
  counts: Decoded<typeof passCountsReader>;
  history: HistoryCounts;
}>;

export function historyPath(key: HistoryKey, cursor: string | null): string {
  const params = new URLSearchParams({
    view: "history",
    from: new Date(key.from).toISOString(),
    to: new Date(key.to).toISOString(),
    limit: String(HISTORY_PAGE_LIMIT),
  });
  if (HAND_STARTED_LISTED) params.set("include", "hand_started");
  if (key.spacecraftId) params.set("spacecraft_id", key.spacecraftId);
  if (key.station) params.set("station", key.station);
  if (key.states?.length) params.set("history_states", key.states.join(","));
  if (cursor !== null) params.set("cursor", cursor);
  return `/missions/${encodeURIComponent(key.missionId)}/passes?${params.toString()}`;
}

/** One page after `cursor` (null: the newest). */
export async function fetchHistoryPage(
  key: HistoryKey,
  cursor: string | null,
  signal: AbortSignal,
): Promise<ApiResult<Page<HistoryRow, HistoryMeta>>> {
  const r = await requestPage(historyPath(key, cursor), historyPageReader, { signal });
  if (!r.ok) return r;
  const { passes, counts, history_counts } = r.value.value;
  return {
    ok: true,
    value: { items: passes, next: r.value.nextCursor, meta: { counts, history: history_counts } },
  };
}
