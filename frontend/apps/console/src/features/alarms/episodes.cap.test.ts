import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/decode.ts";
import { EPISODE_EVENTS_SHOWN, episodeDetail } from "./api/index.ts";
import { episodeFixture } from "./fixtures.ts";

// QA-13201: an episode detail carries the newest EPISODE_EVENTS_SHOWN events (the server's bound),
// the episode's total, the cursor of the page before them and the last escalation. A detail with
// more events than the server's bound is a contract break, never cut silently.
const event = (n: number) => ({
  id: `e${n}`,
  kind: "raised",
  actor: null,
  at: "2026-11-08T02:35:02Z",
  sample: undefined,
  payload: {},
});
const history = { events_total: 0, events_older_cursor: null, last_escalation: null };

describe("an episode's events (QA-13201)", () => {
  it("is the server's bound: 100 newest events", () => {
    expect(EPISODE_EVENTS_SHOWN).toBe(100);
  });

  it("reads the newest events with the total, the older cursor and the last escalation", () => {
    const events = Array.from({ length: EPISODE_EVENTS_SHOWN }, (_, n) => event(n));
    const r = decode(episodeDetail, {
      ...episodeFixture(),
      events,
      events_total: 2_003,
      events_older_cursor: "abc",
      last_escalation: {
        id: "esc",
        at: "2026-11-08T02:36:00Z",
        to: "critical",
        acknowledgement_cleared: null,
        acknowledged_before: true,
        acknowledged_after: false,
      },
    });
    expect(r.ok ? "" : r.error.message).toBe("");
    if (r.ok) {
      expect(r.value.events).toHaveLength(EPISODE_EVENTS_SHOWN);
      expect(r.value.events_total).toBe(2_003);
      expect(r.value.events_older_cursor).toBe("abc");
      expect(r.value.last_escalation?.acknowledged_before).toBe(true);
    }
  });

  it("refuses a detail that holds more than the server's bound", () => {
    const events = Array.from({ length: EPISODE_EVENTS_SHOWN + 1 }, (_, n) => event(n));
    const r = decode(episodeDetail, { ...episodeFixture(), ...history, events });
    expect(r.ok).toBe(false);
  });

  it("refuses a detail without its total", () => {
    const r = decode(episodeDetail, { ...episodeFixture(), events: [] });
    expect(r.ok).toBe(false);
  });
});
