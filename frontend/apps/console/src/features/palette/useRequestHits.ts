import type { ApiResult, MissionId } from "@/api/index.ts";
import { computed, ref, watch, type Ref } from "vue";
import { useDebounce } from "@/debounce.ts";
import { useRemoteQuery, type RemoteState } from "@/api/index.ts";
import {
  fetchGroupPage,
  type CommandTab,
  type GroupPage,
  type GroupRow,
} from "@/features/commands/index.ts";

/** The server takes a search of at most 100 characters (ux U72); longer text is not sent. */
const MAX_TEXT = 100;

/** The page the Commands list asks for; the palette shows no more than one. */
const PAGE = 25;
/** The tabs whose requests still need someone, searched before the closed ones (R107). */
const OPEN_TABS: readonly CommandTab[] = ["awaiting", "pending", "queued"];

/**
 * The command requests a palette's text names, from the Commands list's own search (`q=`), never
 * the mission's whole list (R80, QA-5501). The open tabs are searched first and the closed tab only
 * fills what room is left in the page of 25, so an open request never hides behind closed matches
 * (R107). Typing settles for `debounceMs` before the
 * server is asked; the last rows stay while the next read is out. Blank text asks nothing.
 */
export function useRequestHits(
  missionId: Ref<MissionId | null>,
  text: Ref<string>,
  debounceMs: number,
): Readonly<{
  rows: Ref<readonly GroupRow[]>;
  state: Ref<RemoteState<readonly GroupRow[]>>;
  retry: () => void;
}> {
  const settled = ref("");
  const debounce = useDebounce(debounceMs);
  watch(
    text,
    (next) => {
      const q = next.trim();
      debounce.run(() => {
        settled.value = q;
      });
    },
    { immediate: true },
  );
  const key = computed(() =>
    missionId.value === null || settled.value === "" || settled.value.length > MAX_TEXT
      ? null
      : { m: missionId.value, q: settled.value },
  );
  const read = useRemoteQuery(key, async (k, signal) => {
    const filters = { q: k.q, target: null, stages: [], withdrawnRevision: null };
    const page = (tab: CommandTab) => fetchGroupPage(k.m, filters, tab, null, signal);
    const open = await Promise.all(OPEN_TABS.map(page));
    const failed = open.find((r) => !r.ok);
    if (failed && !failed.ok) return failed;
    const rows = open.flatMap((r) => (r.ok ? r.value.groups : []));
    if (rows.length >= PAGE) return { ok: true as const, value: rows.slice(0, PAGE) };
    const closed: ApiResult<GroupPage> = await page("closed");
    if (!closed.ok) return closed;
    return { ok: true as const, value: [...rows, ...closed.value.groups].slice(0, PAGE) };
  });
  let last: readonly GroupRow[] = [];
  const rows = computed(() => {
    const s = read.state.value;
    if (key.value === null) return (last = []);
    if (s.status === "ready") return (last = s.value);
    return s.status === "loading" ? last : (last = []);
  });
  return { rows, state: read.state, retry: read.refetch };
}
