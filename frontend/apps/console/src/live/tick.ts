import { activeScreenTracker } from "@/observability/screen/scope.ts";

/**
 * The screen's live tick (QA-12501). The reads of one screen that a push affects (the craft's row,
 * its history, its limit intervals, its alarms, the shell's counts) refetch in the same tick instead
 * of each on a window of its own, so a craft in contact (about 60 points a second) costs one read per
 * affected read per window and no read starts behind another.
 *
 * - A push only marks the reads it affects. The first mark after a quiet spell arms one timer
 *   `TICK_BATCH_MS` out (the server announces telemetry in 250 ms windows, so a `telemetry` and a
 *   `limits` hint of one write land in one batch).
 * - When the timer fires, every marked read whose own gap has passed starts in that one call. A read
 *   with a longer gap (the shell's counts) stays marked and joins the first tick after its gap.
 *   The next tick is the one the marked reads with the shortest gap are due for.
 * - Nothing starts while the screen is still loading (the tracker's ready mark): a refetch inside the
 *   load would start behind the page's own reads and hold the ready mark open. They start at the
 *   first tick after it.
 * - A read that several members share (the same `refetch`) starts once per tick.
 * - A reconnect refetches at once (`runNow`): hints were missed while the socket was down.
 */
export const TICK_BATCH_MS = 250;

type Entry = { gap: number; refetch: () => void; dirtyAt: number | null; ranAt: number };

export type TickMember = Readonly<{
  /** A push affects this read: refetch it at the next tick, once however many arrive. */
  mark: () => void;
  /** Refetch now, whatever the window and the screen's state (a reconnect). */
  runNow: () => void;
  leave: () => void;
}>;

const entries = new Set<Entry>();
let timer: ReturnType<typeof setTimeout> | null = null;

const screenSettled = () => activeScreenTracker()?.settled() ?? true;

function arm(settled: () => boolean) {
  if (timer !== null) clearTimeout(timer);
  timer = null;
  // The tick is set by the marked reads with the shortest gap; a slower one (the counts) rides on
  // it when its own gap has passed by then, and only sets the tick when it is the only one marked.
  const marked = [...entries].filter((e) => e.dirtyAt !== null);
  if (marked.length === 0) return;
  const shortest = Math.min(...marked.map((e) => e.gap));
  const at = Math.min(
    ...marked
      .filter((e) => e.gap === shortest)
      .map((e) => Math.max((e.dirtyAt ?? 0) + TICK_BATCH_MS, e.ranAt + e.gap)),
  );
  timer = setTimeout(() => fire(settled), Math.max(0, at - Date.now()));
}

function fire(settled: () => boolean) {
  timer = null;
  if (!settled()) {
    timer = setTimeout(() => fire(settled), TICK_BATCH_MS);
    return;
  }
  const now = Date.now();
  const due = [...entries].filter((e) => e.dirtyAt !== null && e.ranAt + e.gap <= now);
  for (const e of due) {
    e.dirtyAt = null;
    e.ranAt = now;
  }
  arm(settled);
  // One read can sit under several members (the counts under alarms and under telemetry): it
  // starts once; a second call in the same tick would queue a read behind the first.
  for (const refetch of new Set(due.map((e) => e.refetch))) refetch();
}

/** Joins the tick with a read that may refetch at most every `gap` ms. `settled` is the screen's. */
export function joinTick(
  gap: number,
  refetch: () => void,
  settled: () => boolean = screenSettled,
): TickMember {
  const entry: Entry = { gap, refetch, dirtyAt: null, ranAt: -Infinity };
  entries.add(entry);
  return {
    mark: () => {
      if (entry.dirtyAt !== null) return;
      entry.dirtyAt = Date.now();
      arm(settled);
    },
    runNow: () => {
      entry.dirtyAt = null;
      entry.ranAt = Date.now();
      refetch();
      arm(settled);
    },
    leave: () => {
      entries.delete(entry);
      if (entries.size === 0 && timer !== null) {
        clearTimeout(timer);
        timer = null;
      } else arm(settled);
    },
  };
}
