import {
  formatHourMinute,
  formatHourMinuteRange,
  formatMonthDay,
  formatSpan,
  formatWhen,
  isSameUtcDay,
} from "@/ui";
import { isKnown } from "@/api/index.ts";
import type { RepairInfo } from "@/features/scheduling/index.ts";

/** `02:45–10:45Z` today, `11-15 02:45–10:45Z` on another day, both ends dated across midnight. */
function windowText(from: string, to: string, now: Date): string {
  if (!isSameUtcDay(from, to)) return formatSpan(from, to);
  const range = formatHourMinuteRange(from, to);
  return isSameUtcDay(from, now) ? range : `${formatMonthDay(from)} ${range}`;
}

/** `proposed 02:45Z by Northlight`: when the draft run started; `by` is the `byAuthor` suffix. */
export const proposedLine = (startedAt: string, by: string) =>
  `proposed ${formatHourMinute(startedAt)}${by}`;

/** §4 duration: "8 h", "1 h 30 min", "45 min". */
export function hoursWord(seconds: number): string {
  const h = Math.floor(seconds / 3600);
  const m = Math.round((seconds % 3600) / 60);
  if (h && m) return `${h} h ${m} min`;
  return h ? `${h} h` : `${m} min`;
}

/** "from Northlight's change at 02:45Z" / "from the station outage at 02:45Z"; no cause, no clause. */
function causeWords(c: RepairInfo["cause"], now: Date): string | null {
  if (!c || !isKnown(c.kind)) return null;
  const when = `at ${formatWhen(c.since, now)}`;
  return c.kind === "provider_change"
    ? `from ${c.provider_name ? `${c.provider_name}'s` : "the provider's"} change ${when}`
    : `from the station outage ${when}`;
}

/**
 * ux U76: Re-plan's header meta (K2), "Window 02:45–10:45Z · from Northlight's change at 02:45Z ·
 * 8 h by the planning policy · attempt 2 of 3". The last attempt reads as caution; with none left,
 * the attempt part goes and `noneLeft` says why the re-plan can't start.
 */
export function windowMeta(r: RepairInfo, now: Date = new Date()) {
  const next = r.attempts.used + 1;
  const last = r.available && next >= r.attempts.max;
  const attempt = !r.available
    ? null
    : last
      ? `attempt ${next} of ${r.attempts.max}, the last the policy allows`
      : `attempt ${next} of ${r.attempts.max}`;
  const text = [
    `Window ${windowText(r.window.from, r.window.to, now)}`,
    causeWords(r.cause, now),
    `${hoursWord(r.horizon_seconds)} by the planning policy`,
    attempt,
  ]
    .filter((p): p is string => p !== null)
    .join(" · ");
  return { text, last, noneLeft: r.available ? null : noneLeftLine(r.attempts) };
}

/** U76: "No re-plan attempts left (3 of 3). The planning policy sets the limit." */
export const noneLeftLine = (a: Readonly<{ used: number; max: number }>) =>
  `No re-plan attempts left (${a.used} of ${a.max}). The planning policy sets the limit.`;
