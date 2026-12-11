import { formatCount, plural, type OpState, formatMonthDay, formatClock } from "@/ui";
import { contactOpState, contactStateWord } from "@/features/scheduling/index.ts";
import type { Pass } from "../api/index.ts";
import { isHandStarted } from "../handStarted.ts";
import type { HistoryMeta } from "./api.ts";
import {
  DAY_MS,
  isoDay,
  neverLive,
  type HistoryRow,
  type StateFilter,
  type WeekSpan,
} from "./history.ts";

/** ux U78 (6404f0dbd, 55e57636a, 64706b98b): Contacts › History words. */

const md = (t: number) => formatMonthDay(t);
const hms = (t: number) => formatClock(t);

/** '11-14 02:59:40Z' (the phone's Start column; the callout's times). */
export const dayTime = (t: number) => `${md(t)} ${hms(t)}Z`;

/**
 * Window: the date always. '11-14 02:59:40 – 03:08:52Z'; across midnight the end names its day;
 * an end never recorded reads 'no end yet' (U20: claims neither still going nor ended).
 */
export function windowText(row: HistoryRow): string {
  const start = Date.parse(row.starts_at);
  // Defined, never live: one time (api: its realized_at), shown as 'Created …' by the table (U78).
  if (neverLive(row)) return dayTime(start);
  const p = row;
  if (p.ends_at === null) return `${dayTime(start)} – no end yet`;
  const end = Date.parse(p.ends_at);
  const sameDay = isoDay(start) === isoDay(end);
  return `${md(start)} ${hms(start)} – ${sameDay ? "" : `${md(end)} `}${hms(end)}Z`;
}

/**
 * The stepper's middle and the announcement: '11-09 – 11-15', this week '11-16 – now'; §4 adds the
 * year when the week isn't in this year ('2025-12-29 – 2026-01-04').
 */
export function weekLabel(span: WeekSpan, now: number): string {
  const last = span.to - DAY_MS;
  const thisYear = isoDay(now).slice(0, 4);
  const other = isoDay(span.from).slice(0, 4) !== thisYear || isoDay(last).slice(0, 4) !== thisYear;
  const day = (t: number) => (other ? isoDay(t) : md(t));
  return `${day(span.from)} – ${span.current ? "now" : day(last)}`;
}

export type HistoryNames = Readonly<{
  states: readonly StateFilter[];
  spacecraft: string | null;
  station: string | null;
}>;

/** 'Canceled, Rejected · EARENDIL-312 · Fairbanks' (the chosen filters, in the filter line's order). */
export function filterWords(n: HistoryNames): string[] {
  const states = n.states.length ? n.states.map((f) => f.word).join(", ") : null;
  return [states, n.spacecraft, n.station].filter((w): w is string => w !== null);
}

export type RowCounts = Readonly<{ passes: number; handStarted: number }>;

/** The whole filtered week's rows (#907: the server counts them, not the pages loaded). */
export function rowCounts(meta: HistoryMeta): RowCounts {
  return { passes: meta.counts.booked, handStarted: meta.counts.hand_started };
}

/** '1,284 passes', '1,284 passes and 3 hand-started contacts' (U78). */
export function countText(c: RowCounts): string {
  const passes = plural(c.passes, "pass", "passes");
  return c.handStarted ? `${passes} and ${plural(c.handStarted, "hand-started contact")}` : passes;
}

/** Meta: '1,284 PASSES'. */
export function countMeta(count: number): string {
  return `${formatCount(count)} ${count === 1 ? "PASS" : "PASSES"}`;
}

/** Polite: 'Week of 11-09 to 11-15, 1,284 passes.' */
export function announceText(span: WeekSpan, now: number, c: RowCounts): string {
  return `Week of ${weekLabel(span, now).replace(" – ", " to ")}, ${countText(c)}.`;
}

/** Filter line: '212 passes · Canceled · EARENDIL-312 · Fairbanks'. */
export function filterLine(c: RowCounts, n: HistoryNames): string {
  return [countText(c), ...filterWords(n)].join(" · ");
}

export function emptyText(span: WeekSpan, now: number, n: HistoryNames): string {
  const words = filterWords(n);
  if (words.length > 0) return `No passes match: ${[...words, weekLabel(span, now)].join(" · ")}.`;
  return span.current
    ? "No passes have started this week."
    : `No passes between ${md(span.from)} and ${md(span.to - DAY_MS)}.`;
}

/** 'Fairbanks' (the station's name, else its ref); the code shows beside it in mono. */
export function stationName(s: Pass["station"]): string {
  return s.name ?? s.ref ?? "—";
}

/**
 * The State cell: mark + the server's bucket word (#907). A hand-started contact reads its real
 * word (U78: never "Hand-started"); one never live reads '○ Not started' (U78 5d52c9eb2). Canceled
 * keeps an archive cancellation's own words, from the raw state (contacts.md). A bucket this
 * console doesn't know yet claims nothing: Unknown.
 */
export function stateView(row: HistoryRow): Readonly<{ word: string; state: OpState }> {
  const key = row.history_state;
  if (key === "not_started") return { word: "Not started", state: "off" };
  if (key === "unrecognized") return { word: contactStateWord.unknown, state: "stale" };
  if (key === "canceled" && !isHandStarted(row) && row.state === "abandoned_by_archive")
    return {
      word: contactStateWord.canceled_by_archive,
      state: contactOpState("canceled_by_archive"),
    };
  return { word: contactStateWord[key], state: contactOpState(key) };
}

/**
 * The drawer sheet's title, which names it for assistive tech (U78 5d52c9eb2):
 * 'Pass · EARENDIL-312 · Fairbanks', or 'Contact record · EARENDIL-312' for a hand-started one.
 */
export function drawerTitle(
  kind: "pass" | "record",
  spacecraft: string | null,
  station: string | null,
): string {
  const head = kind === "pass" ? "Pass" : "Contact record";
  return [head, spacecraft, kind === "pass" ? station : null]
    .filter((w): w is string => w !== null && w !== "")
    .join(" · ");
}
