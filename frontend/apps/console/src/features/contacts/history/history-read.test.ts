import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId } from "@/api/index.ts";
import { fetchHistoryPage, historyPath, type HistoryKey } from "./api.ts";
import { weekSpan } from "./history.ts";
import { row } from "./testRows.ts";
import {
  announceText,
  countText,
  drawerTitle,
  emptyText,
  filterLine,
  weekLabel,
  windowText,
} from "./words.ts";

const NOW = Date.parse("2026-11-16T10:30:00Z");
const span = weekSpan("2026-11-09", NOW);
const pass = (id: string, starts_at: string, history_state: string) => ({
  id,
  kind: "contact",
  state: "completed",
  pass_phase: null,
  delivery_state: null,
  spacecraft_id: null,
  spacecraft: null,
  station: { ref: "FBK", id: null, code: "FBK", name: "Fairbanks" },
  antenna: null,
  starts_at,
  ends_at: starts_at,
  uplink_capable: null,
  source: { provider: "p", provider_name: "Simulator", synthetic: true },
  max_elevation_deg: null,
  elevation_source: null,
  predicted_pass_id: null,
  plan: null,
  history_state,
});
const zero = {
  requesting: 0,
  requested: 0,
  confirmed: 0,
  in_contact: 0,
  ended: 0,
  rejected: 0,
  unknown: 0,
  canceling: 0,
  canceled: 0,
  not_started: 0,
};
const key: HistoryKey = {
  missionId: missionId("m-1"),
  from: span.from,
  to: span.from + 7 * 86_400_000,
  spacecraftId: "sc-312",
  station: "gs-fbk",
  states: ["ended", "canceled"],
};

afterEach(() => vi.unstubAllGlobals());

describe("History's paged read (#907)", () => {
  it("asks for the history view of the week, newest first, with the filters and cursor", () => {
    const url = new URL(historyPath(key, "c-2"), "http://x");
    expect(url.pathname).toBe("/missions/m-1/passes");
    expect(Object.fromEntries(url.searchParams)).toEqual({
      view: "history",
      from: "2026-11-09T00:00:00.000Z",
      to: "2026-11-16T00:00:00.000Z",
      limit: "200",
      include: "hand_started",
      spacecraft_id: "sc-312",
      station: "gs-fbk",
      history_states: "ended,canceled",
      cursor: "c-2",
    });
    expect(new URL(historyPath({ ...key, states: null }, null), "http://x").search).not.toMatch(
      /history_states|cursor|order|states=/,
    );
  });

  it("reads a page, its whole-window counts and the next cursor; an unknown bucket degrades its row", async () => {
    vi.stubGlobal("fetch", () =>
      Promise.resolve(
        new Response(
          JSON.stringify({
            data: {
              from: "2026-11-09T00:00:00Z",
              to: "2026-11-16T00:00:00Z",
              truncated: false,
              passes: [
                pass("p-2", "2026-11-12T18:40:00Z", "ended"),
                pass("p-1", "2026-11-12T05:12:00Z", "lost_in_space"),
              ],
              counts: {
                total: 1290,
                booked: 1284,
                hand_started: 6,
                in_contact: 0,
                upcoming: 0,
                synthetic: 1284,
              },
              history_counts: { ...zero, ended: 1200, canceled: 84, not_started: 6 },
            },
            meta: { next_cursor: "c-2" },
          }),
        ),
      ),
    );
    const r = await fetchHistoryPage(key, null, new AbortController().signal);
    if (!r.ok) throw new Error(r.error.kind);
    expect(r.value.items.map((p) => [p.id, p.history_state])).toEqual([
      ["p-2", "ended"],
      ["p-1", "unrecognized"],
    ]);
    expect(r.value.next).toBe("c-2");
    expect(r.value.meta.counts.total).toBe(1290);
    expect(r.value.meta.history.canceled).toBe(84);
  });

  it("refuses a page whose counts miss a bucket (all ten are always sent)", async () => {
    const { canceled: _missing, ...nine } = zero;
    vi.stubGlobal("fetch", () =>
      Promise.resolve(
        new Response(
          JSON.stringify({
            data: {
              passes: [],
              counts: {
                total: 0,
                booked: 0,
                hand_started: 0,
                in_contact: 0,
                upcoming: 0,
                synthetic: 0,
              },
              history_counts: nine,
            },
            meta: { next_cursor: null },
          }),
        ),
      ),
    );
    const r = await fetchHistoryPage(key, null, new AbortController().signal);
    expect(r.ok).toBe(false);
  });
});

describe("History words (U78)", () => {
  it("windows carry the date, name a crossed midnight, an unrecorded end, a never-live contact", () => {
    const w = (o: Record<string, unknown>) => windowText(row({ id: "r", ...o }));
    expect(w({ starts_at: "2026-11-14T02:59:40Z", ends_at: "2026-11-14T03:08:52Z" })).toBe(
      "11-14 02:59:40 – 03:08:52Z",
    );
    expect(w({ starts_at: "2026-11-14T23:59:40Z", ends_at: "2026-11-15T00:08:52Z" })).toBe(
      "11-14 23:59:40 – 11-15 00:08:52Z",
    );
    const hand = { booked: false, starts_at: "2026-11-16T02:59:40Z", ends_at: null };
    expect(w({ ...hand, state: "active" })).toBe("11-16 02:59:40Z – no end yet");
    expect(w({ ...hand, state: "defined", history_state: "not_started" })).toBe("11-16 02:59:40Z");
  });

  it("sheet titles name their subject", () => {
    expect(drawerTitle("pass", "EARENDIL-312", "Fairbanks")).toBe(
      "Pass · EARENDIL-312 · Fairbanks",
    );
    expect(drawerTitle("record", "EARENDIL-312", null)).toBe("Contact record · EARENDIL-312");
    expect(drawerTitle("pass", null, null)).toBe("Pass");
  });

  it("week labels, with the year off this year", () => {
    expect(weekLabel(span, NOW)).toBe("11-09 – 11-15");
    expect(weekLabel(weekSpan("2026-11-16", NOW), NOW)).toBe("11-16 – now");
    expect(weekLabel(weekSpan("2025-12-29", NOW), NOW)).toBe("2025-12-29 – 2026-01-04");
  });

  it("counts, the announcement, the filter line and the empty lines", () => {
    const c = { passes: 1284, handStarted: 3 };
    expect(countText(c)).toBe("1,284 passes and 3 hand-started contacts");
    expect(announceText(span, NOW, { passes: 1284, handStarted: 0 })).toBe(
      "Week of 11-09 to 11-15, 1,284 passes.",
    );
    const names = {
      states: [{ key: "canceled", word: "Canceled" }] as const,
      spacecraft: "EARENDIL-312",
      station: "Fairbanks",
    };
    expect(filterLine({ passes: 212, handStarted: 0 }, names)).toBe(
      "212 passes · Canceled · EARENDIL-312 · Fairbanks",
    );
    expect(emptyText(span, NOW, names)).toBe(
      "No passes match: Canceled · EARENDIL-312 · Fairbanks · 11-09 – 11-15.",
    );
    const none = { states: [], spacecraft: null, station: null };
    expect(emptyText(span, NOW, none)).toBe("No passes between 11-09 and 11-15.");
    expect(emptyText(weekSpan("2026-11-16", NOW), NOW, none)).toBe(
      "No passes have started this week.",
    );
  });
});
