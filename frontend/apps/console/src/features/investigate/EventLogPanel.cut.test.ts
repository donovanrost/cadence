import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/decode.ts";
import { episodeDetail } from "@/features/alarms/api/index.ts";
import { episodeFixture } from "@/features/alarms/fixtures.ts";
import { lastValueReadout } from "@/features/alarms/index.ts";
import EventLogPanel from "./EventLogPanel.vue";

// QA-13201: an episode detail holds the newest 100 events and the server's total; the log says how
// many are here of how many there are, offers the older page, and never draws a cut history as the
// whole. The phone's alarm panel reads the last value, never the events.
const event = (n: number) => ({
  id: `e${n}`,
  kind: "raised",
  actor: null,
  at: "2026-11-08T02:35:02Z",
  sample: undefined,
  payload: {},
});
const detail = (held: number, total: number) => {
  const r = decode(episodeDetail, {
    ...episodeFixture(),
    events: Array.from({ length: held }, (_, i) => event(i)),
    events_total: total,
    events_older_cursor: total > held ? "older" : null,
    last_escalation: null,
  });
  if (!r.ok) throw new Error(r.error.message);
  return r.value;
};
const log = (held: number, total: number, over: Record<string, unknown> = {}) =>
  mount(EventLogPanel, {
    props: {
      state: { status: "ready", value: null, receivedAt: new Date() },
      lines: [],
      scid: 312,
      episodeEvents: {
        loaded: held,
        total,
        canLoadOlder: total > held,
        busy: false,
        failed: false,
        ...over,
      },
    },
    global: { stubs: { RouterLink: true } },
  });

describe("the event log over a cut episode", () => {
  it("draws no note while every event is here", () => {
    expect(log(3, 3).text()).not.toContain("alarm events");
  });

  it("says the newest 100 of 2,003 events are listed, from the server's total", () => {
    const wrapper = log(100, 2_003);
    expect(wrapper.text()).toContain("Showing the newest 100 of 2,003 alarm events.");
    expect(wrapper.text()).toContain("Show older alarm events");
  });

  it("asks for the older page when the button is pressed", async () => {
    const wrapper = log(100, 2_003);
    await wrapper.find("button").trigger("click");
    expect(wrapper.emitted("older")).toHaveLength(1);
  });

  it("offers no button once every older event is loaded but some are not here", () => {
    expect(log(150, 2_003, { canLoadOlder: false }).text()).not.toContain("Show older");
  });

  it("says a page that failed", () => {
    expect(log(100, 2_003, { failed: true }).text()).toContain("Could not load older alarm events");
  });
});

describe("the phone's alarm panel", () => {
  it("reads the last value from the episode, not from its events", () => {
    const now = new Date("2026-11-08T02:44:00Z");
    expect(lastValueReadout(detail(100, 2_003), now)).toEqual(lastValueReadout(detail(0, 0), now));
  });
});
