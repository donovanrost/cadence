import { computed, type ComputedRef, type Ref } from "vue";
import { useNow } from "@/ui";
import { useCoarseNow } from "@/features/fleet/index.ts";
import type { Pass } from "./api/index.ts";

/**
 * The clock a pass schedule reads (QA-2407). What a pass is "now" (live, scheduled, done, ahead)
 * changes only when the clock crosses its start or the end of its last millisecond, so the screen
 * reads the latest such instant instead of the 1 Hz clock: its derived rows and bars are built
 * again when a pass starts or ends, not every second. Only the line that draws "now" moves on a
 * coarse step.
 */

/** The instants at which a pass changes status or leaves "ahead", sorted. */
export function transitionTimes(passes: readonly Pass[]): number[] {
  const times: number[] = [];
  for (const p of passes) {
    const start = Date.parse(p.starts_at);
    const end = Date.parse(p.ends_at);
    if (Number.isFinite(start)) times.push(start);
    // `passStatus` calls a pass done when `ends_at < now`: the first millisecond after it.
    if (Number.isFinite(end)) times.push(end + 1);
  }
  return times.sort((a, b) => a - b);
}

/**
 * The latest transition at or before `now`, or 0 before the first. Reading a pass's status at this
 * instant gives the same answer as reading it at `now`.
 */
export function lastTransition(times: readonly number[], now: number): number {
  let lo = 0;
  let hi = times.length;
  while (lo < hi) {
    const mid = (lo + hi) >>> 1;
    if ((times[mid] ?? Infinity) <= now) lo = mid + 1;
    else hi = mid;
  }
  return lo === 0 ? 0 : (times[lo - 1] ?? 0);
}

export type PassClock = Readonly<{
  /** Epoch ms that moves only when a pass changes status. Use it wherever status is derived. */
  statusAt: ComputedRef<number>;
  /** The same instant as a Date, for readers that take the clock's type. */
  statusDate: ComputedRef<Date>;
  /** Epoch ms for the "now" line: a coarse step, so a bar strip is not redrawn each second. */
  line: ComputedRef<number>;
}>;

export function usePassClock(passes: Ref<readonly Pass[]>, lineStepMs = 10_000): PassClock {
  const now = useNow();
  const times = computed(() => transitionTimes(passes.value));
  const statusAt = computed(() => lastTransition(times.value, now.value.getTime()));
  return {
    statusAt,
    statusDate: computed(() => new Date(statusAt.value)),
    line: useCoarseNow(lineStepMs),
  };
}
