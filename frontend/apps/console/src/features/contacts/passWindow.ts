import { formatClock, formatMonthDay, isSameUtcDay } from "@/ui";

/**
 * A pass's window to the second: `02:41:17 – 02:51:17Z`. A pass opened from Now can be days out
 * (U31), so it names its day (`11-15 02:41:17 – …`) unless it's today (UTC).
 */
export function passWindowText(startsAt: string, endsAt: string, now: Date): string {
  const day = isSameUtcDay(startsAt, now) ? "" : `${formatMonthDay(startsAt)} `;
  return `${day}${formatClock(startsAt)} – ${formatClock(endsAt)}Z`;
}
