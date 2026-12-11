/**
 * The one time and number formatting module (design-language §4). Components never format
 * dates themselves. All times are UTC; negatives and countdowns use U+2212.
 */

const MINUS = "−";
const MONTHS = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"];
const WEEKDAYS = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"];

/**
 * What the time formatters take: a `Date`, an ISO-8601 string (`2026-10-23T02:41:17Z`, or a bare
 * `2026-10-23` day, read as 00:00 UTC), or epoch milliseconds. Every one is read as an instant and
 * shown in UTC, so an offset in the string (`+02:00`) is converted, not copied. Input that isn't
 * a time is a caller bug: decode it first, as the formatters before these never guarded it either.
 */
export type Instant = Date | string | number;
const at = (when: Instant): Date => (when instanceof Date ? when : new Date(when));
const pad = (n: number, width = 2) => String(Math.trunc(n)).padStart(width, "0");

function parts(when: Instant) {
  const date = at(when);
  return {
    y: date.getUTCFullYear(),
    mo: pad(date.getUTCMonth() + 1),
    d: pad(date.getUTCDate()),
    h: pad(date.getUTCHours()),
    mi: pad(date.getUTCMinutes()),
    s: pad(date.getUTCSeconds()),
  };
}

/** `02:41:17` */
export function formatClock(date: Instant): string {
  const p = parts(date);
  return `${p.h}:${p.mi}:${p.s}`;
}

/** `02:41Z`: a time of day in a sentence ("activated at 02:41Z"). */
export function formatHourMinute(date: Instant): string {
  const p = parts(date);
  return `${p.h}:${p.mi}Z`;
}

/** `2026-10-23 02:41:17Z` */
export function formatAbsolute(date: Instant): string {
  const p = parts(date);
  return `${p.y}-${p.mo}-${p.d} ${p.h}:${p.mi}:${p.s}Z`;
}

/** `10-23 02:41Z` */
export function formatShort(date: Instant): string {
  const p = parts(date);
  return `${p.mo}-${p.d} ${p.h}:${p.mi}Z`;
}

/**
 * `T−00:04:12` for a future target, `T+00:06:41` for a past one; past a day `T−4d 03:28:39`
 * (§4: hours never exceed 23).
 */
export function formatCountdown(target: Instant, now: Instant): string {
  const delta = Math.round((at(target).getTime() - at(now).getTime()) / 1000);
  const sign = delta > 0 ? MINUS : "+";
  const total = Math.abs(delta);
  const days = Math.floor(total / 86_400);
  const rest = total % 86_400;
  const clock = `${pad(rest / 3600)}:${pad((rest % 3600) / 60)}:${pad(rest % 60)}`;
  return `T${sign}${days > 0 ? `${days}d ` : ""}${clock}`;
}

/** `9m 12s`, `5h 40m`, `45s` */
export function formatDuration(seconds: number): string {
  const total = Math.max(0, Math.round(seconds));
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  if (h > 0) return `${h}h ${pad(m)}m`;
  if (m > 0) return `${m}m ${pad(s)}s`;
  return `${s}s`;
}

const counts = new Intl.NumberFormat("en-US");

/** `4,812`; negatives with U+2212. */
export function formatCount(n: number): string {
  const text = counts.format(Math.abs(n));
  return n < 0 ? `${MINUS}${text}` : text;
}

/** `1 target`, `2 targets` */
export function plural(n: number, singular: string, pluralForm = `${singular}s`): string {
  return `${formatCount(n)} ${n === 1 ? singular : pluralForm}`;
}

/** Two-letter initials for the account button. */
export function initials(name: string): string {
  const words = name.trim().split(/\s+/).filter(Boolean);
  const first = words[0]?.[0] ?? "";
  const last = words.length > 1 ? (words.at(-1)?.[0] ?? "") : (words[0]?.[1] ?? "");
  return (first + last).toUpperCase() || "?";
}

/** `10-23 02:59:40Z` */
export function formatDayTime(date: Instant): string {
  const p = parts(date);
  return `${p.mo}-${p.d} ${p.h}:${p.mi}:${p.s}Z`;
}

/** `T−00:38:10`, `T+1d 02:00:00`: like formatCountdown but folds whole days. */
export function formatRelative(target: Instant, now: Instant): string {
  const delta = Math.round((at(target).getTime() - at(now).getTime()) / 1000);
  const sign = delta > 0 ? MINUS : "+";
  const total = Math.abs(delta);
  const days = Math.floor(total / 86_400);
  const rest = total % 86_400;
  const clock = `${pad(rest / 3600)}:${pad((rest % 3600) / 60)}:${pad(rest % 60)}`;
  return `T${sign}${days > 0 ? `${days}d ` : ""}${clock}`;
}

/** `MET 412:07:14:05` from a mission epoch (only when the mission defines one, decision U7). */
export function formatMet(moment: Instant, epoch: Instant): string {
  const total = Math.max(0, Math.floor((at(moment).getTime() - at(epoch).getTime()) / 1000));
  return `MET ${Math.floor(total / 86_400)}:${pad((total % 86_400) / 3600)}:${pad((total % 3600) / 60)}:${pad(total % 60)}`;
}

/** `2026-10-23`: the UTC day, for keys, query parameters and day comparisons. */
export function formatIsoDay(when: Instant): string {
  const p = parts(when);
  return `${p.y}-${p.mo}-${p.d}`;
}

/** `10-23`: the UTC month and day, for a day named inside a sentence. */
export function formatMonthDay(when: Instant): string {
  const p = parts(when);
  return `${p.mo}-${p.d}`;
}

/** Whether two instants fall on the same UTC day. */
export function isSameUtcDay(a: Instant, b: Instant): boolean {
  return formatIsoDay(a) === formatIsoDay(b);
}

/**
 * `02:41Z` on the day of `now` (UTC), else `10-23 02:41Z`: the short time in a line of prose or a
 * row. `now` may be a bare day (`2026-10-23`) to mean "that day".
 */
export function formatWhen(when: Instant, now: Instant): string {
  return isSameUtcDay(when, now) ? formatHourMinute(when) : formatShort(when);
}

/** `03:10–03:19Z`: one `Z` for a window that starts and ends on the same clock face. */
export function formatHourMinuteRange(from: Instant, to: Instant): string {
  const a = parts(from);
  const b = parts(to);
  return `${a.h}:${a.mi}–${b.h}:${b.mi}Z`;
}

/**
 * `03:10–03:19Z` within one UTC day, `11-14 22:00–11-15 02:00Z` across days: a window whose ends
 * may fall on different days.
 */
export function formatSpan(from: Instant, to: Instant): string {
  if (isSameUtcDay(from, to)) return formatHourMinuteRange(from, to);
  const a = parts(from);
  const b = parts(to);
  return `${a.mo}-${a.d} ${a.h}:${a.mi}–${b.mo}-${b.d} ${b.h}:${b.mi}Z`;
}

/** `02:08:11.204Z`: a sample's own time, to the millisecond. */
export function formatClockMillis(when: Instant): string {
  const ms = pad(at(when).getUTCMilliseconds(), 3);
  return `${formatClock(when)}.${ms}Z`;
}

/** `17 Nov` */
export function formatDayMonth(when: Instant): string {
  const date = at(when);
  return `${date.getUTCDate()} ${MONTHS[date.getUTCMonth()]}`;
}

/** `Tue 17`: a calendar cell. */
export function formatWeekdayDay(when: Instant): string {
  const date = at(when);
  return `${WEEKDAYS[date.getUTCDay()]} ${date.getUTCDate()}`;
}

/** `Tue 17 Nov` */
export function formatWeekdayDayMonth(when: Instant): string {
  const date = at(when);
  return `${WEEKDAYS[date.getUTCDay()]} ${date.getUTCDate()} ${MONTHS[date.getUTCMonth()]}`;
}

/**
 * `0:18`, `14:32`, `62:05`: a short wait, minutes unpadded. Rounds up (a wait of 0.2 s still
 * reads `0:01`) and never goes below `0:00`. For a deadline use `formatCountdown`.
 */
export function formatMinuteSecond(seconds: number): string {
  const total = Math.max(0, Math.ceil(seconds));
  return `${Math.floor(total / 60)}:${pad(total % 60)}`;
}

/** `4.1 GB`, `1.8 MB`, `412 KB`, `900 B`: decimal units, like file managers. */
export function formatBytes(bytes: number): string {
  if (bytes >= 1_000_000_000) return `${(bytes / 1_000_000_000).toFixed(1)} GB`;
  if (bytes >= 1_000_000) return `${(bytes / 1_000_000).toFixed(1)} MB`;
  if (bytes >= 1_000) return `${Math.round(bytes / 1_000)} KB`;
  return `${bytes} B`;
}

/** `50 MiB`, `1.5 MiB`: binary units, for limits the server states in MiB. */
export function formatMiB(bytes: number): string {
  const mib = bytes / 1_048_576;
  return `${Number.isInteger(mib) ? mib : mib.toFixed(1)} MiB`;
}
