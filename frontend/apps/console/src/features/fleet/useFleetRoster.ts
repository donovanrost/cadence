import type { MissionId } from "@/api/index.ts";
import {
  computed,
  onScopeDispose,
  shallowRef,
  toValue,
  watch,
  type MaybeRefOrGetter,
  type Ref,
} from "vue";
import { useScreenReads } from "@/observability/screen/scope.ts";
import { useRemoteQuery, type ApiResult, type RemoteState } from "@/api/index.ts";
import {
  useChannelEvent,
  useChannelSubscription,
  useConnection,
  useMissionInvalidation,
} from "@/live/index.ts";
import {
  FLEET_PAGE_SIZE,
  fetchFleetLayout,
  fetchFleetPage,
  type FleetLayout,
  type FleetPage,
  type FleetQuery,
  type FleetSpacecraft,
} from "./api.ts";
import { FLEET_HEARTBEAT_CHECK_MS, isSilent } from "./heartbeat.ts";
import { applyFleetPush, fleetPushReader } from "./live.ts";
import { patchLayout, patchPage } from "./roster-patch.ts";

/**
 * Re-reads are spaced at least this far apart. A hint inside the gap schedules one trailing read,
 * so the last change is never dropped.
 */
export const FLEET_REFETCH_GAP_MS = 2_000;
/** Telemetry hints only move freshness (last heard, stale), so they re-read at most this often (api ops.md). */
export const FLEET_TELEMETRY_GAP_MS = 10_000;

/** Without a live socket there are no invalidation hints, so the snapshot is polled instead. */
export const FLEET_POLL_OFFLINE_S = 30;

export type FleetRoster = Readonly<{
  /** The first page (or the pages loaded so far) of the mission's fleet, worst first. */
  state: Readonly<Ref<RemoteState<FleetPage>>>;
  /** The whole fleet as compact rows; `loading` forever when the screen did not ask for it. */
  layout: Readonly<Ref<RemoteState<FleetLayout>>>;
  /**
   * When a spacecraft was last heard, as the pushes said it (null before any): newer than the layout
   * row's, which a receipt does not replace. For a hover; not reactive.
   */
  heardAt: (id: string) => string | null;
  /** Reads again (the page chain, and the layout when the screen asked for it). */
  refetch: () => void;
  /** Reads the next page and shows it below the rows held. */
  loadMore: () => void;
  /** True while a page after the first is being read. */
  loadingMore: Readonly<Ref<boolean>>;
}>;

export type RosterOptions = Readonly<{
  /** The filters the page is read with (the server's). */
  query?: MaybeRefOrGetter<FleetQuery>;
  /** Rows per page (1 to 200). */
  pageSize?: number;
  /** Also read `GET /fleet/layout`: the matrix and the constellation (Fleet and Now only). */
  layout?: MaybeRefOrGetter<boolean>;
}>;

/** Leading + trailing throttle that owns its timer; `cancel` drops a scheduled call. */
export function throttle(run: () => void, gapMs: number, clock: () => number = Date.now) {
  let last = -Infinity;
  let timer: ReturnType<typeof setTimeout> | null = null;
  return {
    call: () => {
      if (timer !== null) return;
      const wait = last + gapMs - clock();
      if (wait <= 0) {
        last = clock();
        run();
        return;
      }
      timer = setTimeout(() => {
        timer = null;
        last = clock();
        run();
      }, wait);
    },
    cancel: () => {
      if (timer !== null) clearTimeout(timer);
      timer = null;
    },
  };
}

/** Reads `pages` pages in a chain and answers them as one (the cursor of each is the last's). */
async function readChain(
  missionId: MissionId,
  query: FleetQuery,
  pageSize: number,
  pages: number,
  signal: AbortSignal,
): Promise<ApiResult<FleetPage>> {
  let merged: FleetPage | null = null;
  for (let at = 0; at < pages; at++) {
    const read: ApiResult<FleetPage> = await fetchFleetPage(missionId, query, {
      limit: pageSize,
      cursor: merged?.nextCursor ?? null,
      signal,
    });
    if (!read.ok) return read;
    // A row that moved between two pages can come twice; the later read wins.
    const rows = new Map<string, FleetSpacecraft>();
    for (const sc of [...(merged?.spacecraft ?? []), ...read.value.spacecraft]) rows.set(sc.id, sc);
    merged = { ...read.value, spacecraft: [...rows.values()] };
    if (merged.nextCursor === null) break;
  }
  return merged === null
    ? { ok: false, error: { kind: "malformed", message: "no page" } }
    : { ok: true, value: merged };
}

/**
 * The roster of Fleet and Now (R50c): the first page of the worst-first fleet, optionally the
 * compact layout, kept right by the opt-in `fleet` push. The push carries no row bodies (R50a): the
 * layout is patched by id, the envelope and receipts are patched into the page, and a state that
 * moved reads the page again, throttled to `FLEET_REFETCH_GAP_MS`. On a seq gap or an inconsistent
 * delta it resubscribes; while the socket is down it polls, and a push that goes silent marks the
 * data stale (QA-2412). `missionId: null` pauses. Every other screen asks for names, not the fleet
 * (`useSpacecraftNames`, `useSpacecraftSearch`).
 */
export function useFleetRoster(
  missionId: Readonly<Ref<MissionId | null>>,
  options: RosterOptions = {},
): FleetRoster {
  const pageSize = options.pageSize ?? FLEET_PAGE_SIZE;
  const wantLayout = computed(() => toValue(options.layout) === true);
  /** Pages the screen shows; the page read walks that many. */
  let pages = 1;
  const key = computed(() =>
    missionId.value === null
      ? null
      : { missionId: missionId.value, query: toValue(options.query) ?? {} },
  );
  let readKey = "";
  const read = useRemoteQuery(key, (k, signal) => {
    // Another mission or other filters start again at the first page.
    const signature = JSON.stringify(k);
    if (signature !== readKey) pages = 1;
    readKey = signature;
    return readChain(k.missionId, k.query, pageSize, pages, signal);
  });
  const layoutRead = useRemoteQuery(
    computed(() => (wantLayout.value ? missionId.value : null)),
    (id, signal) => fetchFleetLayout(id, signal),
  );
  const loadingMore = shallowRef(false);
  /** What the screen shows: the read, with the pushes patched in. */
  const shown = shallowRef<RemoteState<FleetPage>>({ status: "loading" });
  watch(
    read.state,
    (next) => {
      shown.value = next;
      loadingMore.value = false;
    },
    { immediate: true },
  );
  const shownLayout = shallowRef<RemoteState<FleetLayout>>({ status: "loading" });
  watch(layoutRead.state, (next) => (shownLayout.value = next), { immediate: true });

  const connection = useConnection();
  /** The receipts the pushes carried, by spacecraft: what the matrix hover says (R66). */
  const heard = new Map<string, string>();
  /** The last push seen: the stream's `seq` and when it came (the heartbeat). */
  const pushed = shallowRef<{ seq: number; at: Date } | null>(null);
  const refetchAll = () => {
    read.refetch();
    if (wantLayout.value) layoutRead.refetch();
  };
  const throttled = throttle(refetchAll, FLEET_REFETCH_GAP_MS);
  const reads = useScreenReads();
  /** The push went silent (no heartbeat): the snapshot is stale and the GET fallback is back (QA-2412). */
  const silent = shallowRef(false);
  let releaseSilence: (() => void) | null = null;
  const endSilence = () => {
    silent.value = false;
    releaseSilence?.();
    releaseSilence = null;
  };
  /** While pushes arrive, invalidation hints don't read again (realtime.md). */
  const refetchUnlessLive = () => {
    if (pushed.value === null || silent.value) throttled.call();
  };
  useMissionInvalidation(
    missionId,
    ["alarms", "limits", "spacecraft", "commanding"],
    refetchUnlessLive,
  );
  const telemetry = throttle(refetchUnlessLive, FLEET_TELEMETRY_GAP_MS);
  useMissionInvalidation(missionId, ["telemetry"], telemetry.call);

  const topic = computed(() => (missionId.value ? `mission:${missionId.value}` : null));
  const { resubscribe } = useChannelSubscription(topic, {
    subscribe: ["fleet:subscribe", {}],
    unsubscribe: ["fleet:unsubscribe", {}],
  });
  const restart = () => {
    pushed.value = null;
    endSilence();
    resubscribe();
    throttled.call();
  };
  const pageReread = throttle(read.refetch, FLEET_REFETCH_GAP_MS);
  useChannelEvent(topic, "fleet", fleetPushReader, {
    onEvent: (push) => {
      const result = applyFleetPush(pushed.value?.seq ?? 0, push);
      if (!result.ok) return restart();
      pushed.value = { seq: result.seq, at: new Date() };
      endSilence();
      if (push.full) heard.clear();
      for (const row of push.layout)
        if (row.last_received_at !== null) heard.set(row.id, row.last_received_at);
      for (const [id, at] of Object.entries(push.heard)) heard.set(id, at);
      const page = shown.value;
      if (page.status === "ready") shown.value = { ...page, value: patchPage(page.value, push) };
      const held = shownLayout.value;
      if (held.status !== "ready") return;
      const patch = patchLayout(held.value, push);
      shownLayout.value = { ...held, value: patch.layout };
      if (patch.material) pageReread.call();
    },
    // A rejoin starts a new channel process: the helper resubscribes and seq restarts at 1.
    onResync: () => {
      pushed.value = null;
      endSilence();
      throttled.call();
    },
    onMalformed: restart,
    firstFrame: true,
  });
  watch(missionId, () => {
    heard.clear();
    pushed.value = null;
    endSilence();
  });
  // The heartbeat: ticks every 10 s always push, so silence on a live socket means the server
  // can't read the fleet. Show the snapshot as stale and poll GET /fleet until a push returns.
  let fallbackAt = 0;
  const heartbeat = setInterval(() => {
    const last = pushed.value;
    if (last === null || connection.value !== "live") return;
    const now = Date.now();
    if (!silent.value) {
      if (!isSilent(last.at, now)) return;
      silent.value = true;
      releaseSilence = reads.markStale();
      fallbackAt = now;
      throttled.call();
    } else if (now - fallbackAt >= FLEET_POLL_OFFLINE_S * 1000) {
      fallbackAt = now;
      throttled.call();
    }
  }, FLEET_HEARTBEAT_CHECK_MS);

  let poll: ReturnType<typeof setInterval> | null = null;
  const stopPoll = () => {
    if (poll !== null) clearInterval(poll);
    poll = null;
  };
  watch(
    connection,
    (now, before) => {
      stopPoll();
      if (now !== "live") {
        pushed.value = null;
        endSilence();
        poll = setInterval(throttled.call, FLEET_POLL_OFFLINE_S * 1000);
      }
      // Hints were missed while offline; reconnect resync also reads, the throttle merges them.
      else if (before === "offline") throttled.call();
    },
    { immediate: true },
  );
  onScopeDispose(() => {
    throttled.cancel();
    pageReread.cancel();
    telemetry.cancel();
    stopPoll();
    clearInterval(heartbeat);
    releaseSilence?.();
  });

  /** Silent: the last read is all there is, and the channel is down. */
  function staleIfSilent<T>(state: RemoteState<T>): RemoteState<T> {
    if (!silent.value || !pushed.value || state.status !== "ready") return state;
    return { ...state, stale: { reason: "no_heartbeat", since: pushed.value.at } };
  }
  return {
    state: computed(() => staleIfSilent(shown.value)),
    layout: computed(() => staleIfSilent(shownLayout.value)),
    heardAt: (id) => heard.get(id) ?? null,
    refetch: refetchAll,
    loadMore: () => {
      const page = shown.value;
      if (page.status !== "ready" || page.value.nextCursor === null || loadingMore.value) return;
      pages += 1;
      loadingMore.value = true;
      read.refetch();
    },
    loadingMore,
  };
}
