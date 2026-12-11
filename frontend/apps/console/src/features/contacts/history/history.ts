import { formatIsoDay } from "@/ui";
import type { LocationQuery } from "vue-router";
import { contactStateWord } from "@/features/scheduling/index.ts";
import type { Pass } from "../api/index.ts";
import type { HandStartedContact } from "../handStarted.ts";

/**
 * Contacts › History (§11c(C) A12, ux U78): booked passes whose window has started, newest first,
 * one ISO week at a time (Monday 00:00Z to Monday; the passes read caps a window at 7 days).
 * `?week=` is the Monday; any other date normalizes to its week. The current week runs to now.
 */
export const DAY_MS = 86_400_000;
export const WEEK_MS = 7 * DAY_MS;

export const isoDay = (t: number) => formatIsoDay(new Date(t));
const dayStart = (t: number) => Math.floor(t / DAY_MS) * DAY_MS;
const parseDay = (v: string) => Date.parse(`${v}T00:00:00Z`);

/** The Monday 00:00Z on or before `t`. */
export function mondayOf(t: number): number {
  const d = dayStart(t);
  // getUTCDay: Sunday 0 … Saturday 6; Monday-based offset 0 … 6.
  return d - ((new Date(d).getUTCDay() + 6) % 7) * DAY_MS;
}

/**
 * U78: History lists hand-started contacts (`include=hand_started`, api's opt-in `booked: false`
 * rows; live 11-16 08:16Z). Off, it asks for booked passes only and says so in a foot line.
 */
export const HAND_STARTED_LISTED = true;

/**
 * #907: the server's History buckets (contacts.md "History view"), one per row as
 * `history_state` and counted whole-window in `history_counts`. `not_started` is a hand-started
 * contact that never went live: a count and a row word, never a filter.
 */
export const historyStates = [
  "requesting",
  "requested",
  "confirmed",
  "in_contact",
  "ended",
  "rejected",
  "unknown",
  "canceling",
  "canceled",
  "not_started",
] as const;
export type HistoryState = (typeof historyStates)[number];
export type SelectableState = Exclude<HistoryState, "not_started">;

/** The State filter (U78): the buckets a person can choose, in this order, sent as history_states. */
export const stateFilters: readonly Readonly<{ key: SelectableState; word: string }>[] = (
  [
    "requesting",
    "requested",
    "confirmed",
    "in_contact",
    "ended",
    "rejected",
    "unknown",
    "canceling",
    "canceled",
  ] as const
).map((key) => ({ key, word: contactStateWord[key] }));

export type StateFilter = (typeof stateFilters)[number];
export type StateFilterKey = StateFilter["key"];

export type HistoryQuery = Readonly<{
  /** The week's Monday, `YYYY-MM-DD`. */
  week: string;
  spacecraftId: string | null;
  station: string | null;
  /** The chosen State words (`?state=confirmed,in_contact`), in the filter's order. */
  states: readonly StateFilter[];
  /** The pass open in the drawer (`?contact=`). */
  contact: string | null;
}>;

const DAY_RE = /^\d{4}-\d{2}-\d{2}$/;

function text(v: LocationQuery[string] | undefined): string | null {
  return typeof v === "string" && v !== "" ? v : null;
}

/** A valid `YYYY-MM-DD`, else null (2026-02-30 is not a day). */
export function validDay(v: string | null): number | null {
  if (!v || !DAY_RE.test(v)) return null;
  const t = parseDay(v);
  return Number.isFinite(t) && isoDay(t) === v ? t : null;
}

export function currentWeek(now: number): string {
  return isoDay(mondayOf(now));
}

function parseWeek(v: string | null, now: number): string {
  const t = validDay(v);
  if (t === null) return currentWeek(now);
  const monday = mondayOf(t);
  // A later week has nothing that has started (Live and Plan own the future).
  return monday > mondayOf(now) ? currentWeek(now) : isoDay(monday);
}

/** `?state=` keys back to their filters; unknown keys drop. */
export function parseStateFilters(v: string | null): StateFilter[] {
  const keys = new Set(v ? v.split(",") : []);
  return stateFilters.filter((f) => keys.has(f.key));
}

/** What `history_states=` sends for the chosen words, or null for every bucket. */
export function apiHistoryStates(
  chosen: readonly StateFilter[],
): readonly SelectableState[] | null {
  return chosen.length === 0 ? null : chosen.map((f) => f.key);
}

export function parseHistoryQuery(q: LocationQuery, now: number): HistoryQuery {
  return {
    week: parseWeek(text(q.week), now),
    spacecraftId: text(q.spacecraft),
    station: text(q.station),
    states: parseStateFilters(text(q.state)),
    contact: text(q.contact),
  };
}

export type WeekSpan = Readonly<{ from: number; to: number; current: boolean }>;

/** The week's span: Monday 00:00Z to the next Monday, or to now for the current week. */
export function weekSpan(week: string, now: number): WeekSpan {
  const from = parseDay(week);
  const current = from === mondayOf(now);
  return { from, to: current ? now : from + WEEK_MS, current };
}

/** The Monday `by` weeks away, or null past the current week. */
export function stepWeek(week: string, by: number, now: number): string | null {
  const next = parseDay(week) + by * WEEK_MS;
  return next > mondayOf(now) ? null : isoDay(next);
}

/**
 * A History row: a reservation's pass, or a hand-started contact (U78, `booked: false`), with the
 * server's bucket for it (#907). A bucket this console doesn't know yet reads "unrecognized".
 */
export type HistoryRow = (Pass | HandStartedContact) &
  Readonly<{ history_state: HistoryState | "unrecognized" }>;

/** A hand-started contact that never went live (#907's `not_started`): it shows when it was made. */
export const neverLive = (row: HistoryRow): boolean => row.history_state === "not_started";
