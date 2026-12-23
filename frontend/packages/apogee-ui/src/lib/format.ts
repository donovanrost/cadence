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

/** What a formatter prints for a value that is not a time or not a number (design-language §4). */
export const NOT_KNOWN = "Not known";

/**
 * A formatter was handed something it cannot print. In dev and tests that is a caller bug and
 * throws, so it is fixed at the caller; in production the screen says it plainly instead of
 * printing 1970, NaN or a countdown to nothing.
 */
function notKnown(what: string, value: unknown): string {
  if (import.meta.env.DEV) throw new TypeError(`${what}: not known (${String(value)})`);
  return NOT_KNOWN;
}

const DAY = /^\d{4}-\d{2}-\d{2}$/;
const STAMP = /^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}(:\d{2}(\.\d+)?)?(Z|[+-]\d{2}(:?\d{2})?)$/;

/**
 * The instant, or null when the value is not a time. A string must say its zone (`Z` or an offset)
 * or be a bare day: a zone-less time would be read in the viewer's zone and labelled Z.
 */
function at(when: unknown): Date | null {
  let date: Date;
  if (when instanceof Date) date = when;
  else if (typeof when === "number" && Number.isFinite(when)) date = new Date(when);
  else if (typeof when === "string" && (DAY.test(when) || STAMP.test(when))) date = new Date(when);
  else return null;
  return Number.isNaN(date.getTime()) ? null : date;
}

const pad = (n: number, width = 2) => String(Math.trunc(n)).padStart(width, "0");

function parts(when: Instant) {
  const date = at(when);
  if (!date) return null;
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
export function formatClock(when: Instant): string {
  const p = parts(when);
  return p ? `${p.h}:${p.mi}:${p.s}` : notKnown("formatClock", when);
}

/** `02:41Z`: a time of day in a sentence ("activated at 02:41Z"). */
export function formatHourMinute(when: Instant): string {
  const p = parts(when);
  return p ? `${p.h}:${p.mi}Z` : notKnown("formatHourMinute", when);
}

/** `2026-10-23 02:41:17Z` */
export function formatAbsolute(when: Instant): string {
  const p = parts(when);
  return p ? `${p.y}-${p.mo}-${p.d} ${p.h}:${p.mi}:${p.s}Z` : notKnown("formatAbsolute", when);
}

/** `10-23 02:41Z` */
export function formatShort(when: Instant): string {
  const p = parts(when);
  return p ? `${p.mo}-${p.d} ${p.h}:${p.mi}Z` : notKnown("formatShort", when);
}

/** Seconds from `now` to `target`, or null when either is not a time. */
function secondsUntil(target: Instant, now: Instant): number | null {
  const a = at(target);
  const b = at(now);
  return a && b ? Math.round((a.getTime() - b.getTime()) / 1000) : null;
}

function countdownText(delta: number): string {
  const sign = delta > 0 ? MINUS : "+";
  const total = Math.abs(delta);
  const days = Math.floor(total / 86_400);
  const rest = total % 86_400;
  const clock = `${pad(rest / 3600)}:${pad((rest % 3600) / 60)}:${pad(rest % 60)}`;
  return `T${sign}${days > 0 ? `${days}d ` : ""}${clock}`;
}

/**
 * `T−00:04:12` for a future target, `T+00:06:41` for a past one; past a day `T−4d 03:28:39`
 * (§4: hours never exceed 23).
 */
export function formatCountdown(target: Instant, now: Instant): string {
  const delta = secondsUntil(target, now);
  return delta === null ? notKnown("formatCountdown", target) : countdownText(delta);
}

/** `9m 12s`, `5h 40m`, `45s` */
export function formatDuration(seconds: number): string {
  if (!Number.isFinite(seconds)) return notKnown("formatDuration", seconds);
  const total = Math.max(0, Math.round(seconds));
  const h = Math.floor(total / 3600);
  const m = Math.floor((total % 3600) / 60);
  const s = total % 60;
  if (h > 0) return `${h}h ${pad(m)}m`;
  if (m > 0) return `${m}m ${pad(s)}s`;
  return `${s}s`;
}

const counts = new Intl.NumberFormat("en-US");

/** `4,812`; negatives with U+2212, and a value that rounds to zero is `0`, never `−0`. */
export function formatCount(n: number): string {
  if (!Number.isFinite(n)) return notKnown("formatCount", n);
  const text = counts.format(Math.abs(n));
  return n < 0 && /[1-9]/.test(text) ? `${MINUS}${text}` : text;
}

/** `1 target`, `2 targets` */
export function plural(n: number, singular: string, pluralForm = `${singular}s`): string {
  const text = formatCount(n);
  return `${text} ${text === "1" ? singular : pluralForm}`;
}

/** Two-letter initials for the account button. */
export function initials(name: string): string {
  const words = name.trim().split(/\s+/).filter(Boolean);
  const first = words[0]?.[0] ?? "";
  const last = words.length > 1 ? (words.at(-1)?.[0] ?? "") : (words[0]?.[1] ?? "");
  return (first + last).toUpperCase() || "?";
}

/** `10-23 02:59:40Z` */
export function formatDayTime(when: Instant): string {
  const p = parts(when);
  return p ? `${p.mo}-${p.d} ${p.h}:${p.mi}:${p.s}Z` : notKnown("formatDayTime", when);
}

/** `T−00:38:10`, `T+1d 02:00:00`: like formatCountdown but folds whole days. */
export function formatRelative(target: Instant, now: Instant): string {
  const delta = secondsUntil(target, now);
  return delta === null ? notKnown("formatRelative", target) : countdownText(delta);
}

/** `MET 412:07:14:05` from a mission epoch (only when the mission defines one, decision U7). */
export function formatMet(moment: Instant, epoch: Instant): string {
  const delta = secondsUntil(moment, epoch);
  if (delta === null) return notKnown("formatMet", moment);
  const total = Math.max(0, delta);
  return `MET ${Math.floor(total / 86_400)}:${pad((total % 86_400) / 3600)}:${pad((total % 3600) / 60)}:${pad(total % 60)}`;
}

/** `2026-10-23`: the UTC day, for keys, query parameters and day comparisons. */
export function formatIsoDay(when: Instant): string {
  const p = parts(when);
  return p ? `${p.y}-${p.mo}-${p.d}` : notKnown("formatIsoDay", when);
}

/** `10-23`: the UTC month and day, for a day named inside a sentence. */
export function formatMonthDay(when: Instant): string {
  const p = parts(when);
  return p ? `${p.mo}-${p.d}` : notKnown("formatMonthDay", when);
}

/** Whether two instants fall on the same UTC day. */
export function isSameUtcDay(a: Instant, b: Instant): boolean {
  const pa = parts(a);
  const pb = parts(b);
  if (!pa || !pb) return false;
  return pa.y === pb.y && pa.mo === pb.mo && pa.d === pb.d;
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
  if (!a || !b) return notKnown("formatHourMinuteRange", a ? to : from);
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
  if (!a || !b) return notKnown("formatSpan", a ? to : from);
  return `${a.mo}-${a.d} ${a.h}:${a.mi}–${b.mo}-${b.d} ${b.h}:${b.mi}Z`;
}

/** `02:08:11.204Z`: a sample's own time, to the millisecond. */
export function formatClockMillis(when: Instant): string {
  const date = at(when);
  if (!date) return notKnown("formatClockMillis", when);
  return `${formatClock(date)}.${pad(date.getUTCMilliseconds(), 3)}Z`;
}

/** `17 Nov` */
export function formatDayMonth(when: Instant): string {
  const date = at(when);
  if (!date) return notKnown("formatDayMonth", when);
  return `${date.getUTCDate()} ${MONTHS[date.getUTCMonth()] ?? ""}`;
}

/** `Tue 17`: a calendar cell. */
export function formatWeekdayDay(when: Instant): string {
  const date = at(when);
  if (!date) return notKnown("formatWeekdayDay", when);
  return `${WEEKDAYS[date.getUTCDay()] ?? ""} ${date.getUTCDate()}`;
}

/** `Tue 17 Nov` */
export function formatWeekdayDayMonth(when: Instant): string {
  const date = at(when);
  if (!date) return notKnown("formatWeekdayDayMonth", when);
  return `${WEEKDAYS[date.getUTCDay()] ?? ""} ${date.getUTCDate()} ${MONTHS[date.getUTCMonth()] ?? ""}`;
}

/**
 * `0:18`, `14:32`, `62:05`: a short wait, minutes unpadded. Rounds up (a wait of 0.2 s still
 * reads `0:01`) and never goes below `0:00`. For a deadline use `formatCountdown`.
 */
export function formatMinuteSecond(seconds: number): string {
  if (!Number.isFinite(seconds)) return notKnown("formatMinuteSecond", seconds);
  const total = Math.max(0, Math.ceil(seconds));
  return `${Math.floor(total / 60)}:${pad(total % 60)}`;
}

/**
 * `4.1 GB`, `1.8 MB`, `412 KB`, `900 B`: decimal units, like file managers. A value that rounds up
 * to the next unit prints in it (`1.0 MB`, never `1000 KB`).
 */
export function formatBytes(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes < 0) return notKnown("formatBytes", bytes);
  if (Math.round(bytes) < 1_000) return `${Math.round(bytes)} B`;
  if (Math.round(bytes / 1_000) < 1_000) return `${Math.round(bytes / 1_000)} KB`;
  if (Number((bytes / 1_000_000).toFixed(1)) < 1_000) return `${(bytes / 1_000_000).toFixed(1)} MB`;
  return `${(bytes / 1_000_000_000).toFixed(1)} GB`;
}

/** `50 MiB`, `1.5 MiB`: binary units, for limits the server states in MiB. */
export function formatMiB(bytes: number): string {
  if (!Number.isFinite(bytes) || bytes < 0) return notKnown("formatMiB", bytes);
  const mib = bytes / 1_048_576;
  return `${Number.isInteger(mib) ? mib : mib.toFixed(1)} MiB`;
}
