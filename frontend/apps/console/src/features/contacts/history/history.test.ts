import { describe, expect, it } from "vite-plus/test";
import {
  apiHistoryStates,
  mondayOf,
  neverLive,
  parseHistoryQuery,
  stateFilters,
  stepWeek,
  weekSpan,
} from "./history.ts";
import { stateView } from "./words.ts";
import { row } from "./testRows.ts";

/** Monday 2026-11-16 10:30Z: this week is 11-16 – now. */
const NOW = Date.parse("2026-11-16T10:30:00Z");

describe("History weeks (U78)", () => {
  it("weeks are ISO, Monday 00:00Z; ?week= normalizes and a future or bad one is this week", () => {
    expect(new Date(mondayOf(Date.parse("2026-11-15T23:59:59Z"))).toISOString()).toBe(
      "2026-11-09T00:00:00.000Z",
    );
    const week = (v: string | undefined) => parseHistoryQuery(v ? { week: v } : {}, NOW).week;
    expect(week(undefined)).toBe("2026-11-16");
    expect(week("2026-11-12")).toBe("2026-11-09");
    expect(week("2026-11-30")).toBe("2026-11-16");
    expect(week("2026-02-30")).toBe("2026-11-16");
    expect(week("nonsense")).toBe("2026-11-16");
  });

  it("this week runs to now; Newer stops at it", () => {
    const span = weekSpan("2026-11-16", NOW);
    expect(span).toEqual({ from: Date.parse("2026-11-16T00:00:00Z"), to: NOW, current: true });
    expect(weekSpan("2026-11-09", NOW).current).toBe(false);
    expect(stepWeek("2026-11-16", 1, NOW)).toBeNull();
    expect(stepWeek("2026-11-09", 1, NOW)).toBe("2026-11-16");
    expect(stepWeek("2026-11-16", -1, NOW)).toBe("2026-11-09");
  });
});

describe("History's State filter (#907 buckets)", () => {
  it("offers the nine buckets a person can choose, never Not started, in the console's words", () => {
    expect(stateFilters.map((f) => f.key)).toEqual([
      "requesting",
      "requested",
      "confirmed",
      "in_contact",
      "ended",
      "rejected",
      "unknown",
      "canceling",
      "canceled",
    ]);
    expect(stateFilters.find((f) => f.key === "ended")?.word).toBe("Ended · not verified");
  });

  it("keys go in ?state= and to the read as history_states; unknown keys drop", () => {
    const q = parseHistoryQuery({ state: "in_contact,unknown,not_started,bogus" }, NOW);
    expect(q.states.map((f) => f.key)).toEqual(["in_contact", "unknown"]);
    expect(apiHistoryStates(q.states)).toEqual(["in_contact", "unknown"]);
    expect(apiHistoryStates([])).toBeNull();
  });
});

describe("History rows read their bucket (#907)", () => {
  it("say the bucket's word, whatever the raw state", () => {
    const live = row({
      id: "b",
      state: "confirmed",
      pass_phase: "pass",
      history_state: "in_contact",
    });
    expect(stateView(live)).toEqual({ word: "In contact", state: "live" });
    const hand = row({ id: "rc-1", booked: false, state: "stopped", history_state: "ended" });
    expect(stateView(hand).word).toBe("Ended · not verified");
  });

  it("an archive cancellation is Canceled's and keeps its own words", () => {
    const archived = row({ id: "x", state: "abandoned_by_archive", history_state: "canceled" });
    expect(stateView(archived).word).toBe("Canceled: the provider was archived");
    const canceled = row({ id: "y", state: "canceled", history_state: "canceled" });
    expect(stateView(canceled).word).toBe("Canceled");
  });

  it("a contact that never went live reads Not started and shows when it was made", () => {
    const swept = row({
      id: "rc-9",
      booked: false,
      state: "stopped",
      not_started: true,
      history_state: "not_started",
    });
    expect(neverLive(swept)).toBe(true);
    expect(stateView(swept)).toEqual({ word: "Not started", state: "off" });
  });

  it("a bucket this console doesn't know yet claims nothing: Unknown", () => {
    const odd = row({ id: "z", history_state: "unrecognized" });
    expect(stateView(odd)).toEqual({ word: "Unknown", state: "stale" });
  });
});
