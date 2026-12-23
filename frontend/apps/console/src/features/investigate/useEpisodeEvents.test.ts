import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { ref } from "vue";
import { decode } from "@/api/decode.ts";
import { missionId as missionIdReader } from "@/api/index.ts";
import { episodeDetail, type EpisodeDetail } from "@/features/alarms/api/index.ts";
import { episodeFixture } from "@/features/alarms/fixtures.ts";
import { useEpisodeEvents } from "./useEpisodeEvents.ts";

// QA-13201: the episode's loaded events are the newest the detail holds plus the older pages the
// operator asked for; a refreshed detail adds to them and never drops them.
const event = (n: number) => ({
  id: `e${String(n).padStart(4, "0")}`,
  kind: "note",
  actor: null,
  at: new Date(Date.UTC(2026, 10, 8, 2, 0, n)).toISOString(),
  payload: {},
});
const range = (from: number, to: number) =>
  Array.from({ length: to - from + 1 }, (_, i) => event(from + i));
const detail = (
  events: ReturnType<typeof event>[],
  total: number,
  cursor: string | null,
  id = "ep1",
) => {
  const r = decode(episodeDetail, {
    ...episodeFixture({ id }),
    events,
    events_total: total,
    events_older_cursor: cursor,
    last_escalation: null,
  });
  if (!r.ok) throw new Error(r.error.message);
  return r.value;
};
const missionId = ref(missionIdReader("m1"));
const pageBody = (events: unknown[], next: string | null) =>
  new Response(JSON.stringify({ data: { events }, meta: { next_cursor: next } }), { status: 200 });

afterEach(() => vi.unstubAllGlobals());

describe("useEpisodeEvents", () => {
  it("holds the detail's events, oldest first, and the server's total", () => {
    const d = ref<EpisodeDetail | null>(detail(range(901, 1000), 1_000, "c1"));
    const events = useEpisodeEvents(missionId, d);
    expect(events.shown.value).toHaveLength(100);
    expect(events.shown.value[0]?.id).toBe("e0901");
    expect(events.total.value).toBe(1_000);
    expect(events.canLoadOlder.value).toBe(true);
  });

  it("pages older events in from the cursor and stops at the start", async () => {
    const fetchMock = vi.fn(async () => pageBody(range(801, 900), null));
    vi.stubGlobal("fetch", fetchMock);
    const d = ref<EpisodeDetail | null>(detail(range(901, 1000), 1_000, "c1"));
    const events = useEpisodeEvents(missionId, d);
    await events.older();
    expect(events.shown.value).toHaveLength(200);
    expect(events.shown.value[0]?.id).toBe("e0801");
    expect(events.canLoadOlder.value).toBe(false);
    const url = String((fetchMock.mock.calls[0] as unknown[])[0]);
    expect(url).toContain("/alarm-episodes/ep1/events?");
    expect(url).toContain("cursor=c1");
    expect(url).toContain("limit=200");
  });

  it("keeps what is loaded when the detail refreshes with newer events", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => pageBody(range(801, 900), "c0")),
    );
    const d = ref<EpisodeDetail | null>(detail(range(901, 1000), 1_000, "c1"));
    const events = useEpisodeEvents(missionId, d);
    await events.older();
    d.value = detail(range(951, 1050), 1_050, "c1");
    await Promise.resolve();
    expect(events.shown.value).toHaveLength(250);
    expect(events.shown.value.at(-1)?.id).toBe("e1050");
    expect(events.total.value).toBe(1_050);
    expect(events.canLoadOlder.value).toBe(true);
  });

  it("takes the new window when a refresh leaves a gap after what is held", async () => {
    const fetchMock = vi.fn(async () => pageBody(range(31, 130), "c0"));
    vi.stubGlobal("fetch", fetchMock);
    const d = ref<EpisodeDetail | null>(detail(range(1, 30), 30, null));
    const events = useEpisodeEvents(missionId, d);
    expect(events.shown.value).toHaveLength(30);
    // 200 events arrived between two reads: the new window (131 to 230) does not touch the 30 held.
    d.value = detail(range(131, 230), 230, "c2");
    await Promise.resolve();
    expect(events.shown.value).toHaveLength(100);
    expect(events.shown.value[0]?.id).toBe("e0131");
    expect(events.total.value).toBe(230);
    expect(events.canLoadOlder.value).toBe(true);
    await events.older();
    expect(String((fetchMock.mock.calls[0] as unknown[])[0])).toContain("cursor=c2");
    expect(events.shown.value).toHaveLength(200);
    expect(events.shown.value[0]?.id).toBe("e0031");
  });

  it("keeps what is held when the new window is the next 100 exactly", async () => {
    const d = ref<EpisodeDetail | null>(detail(range(1, 30), 30, null));
    const events = useEpisodeEvents(missionId, d);
    d.value = detail(range(31, 130), 130, "c2");
    await Promise.resolve();
    expect(events.shown.value).toHaveLength(130);
  });

  it("says a failed page and can try again", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => new Response("{}", { status: 503 })),
    );
    const d = ref<EpisodeDetail | null>(detail(range(901, 1000), 1_000, "c1"));
    const events = useEpisodeEvents(missionId, d);
    await events.older();
    expect(events.failed.value).toBe(true);
    expect(events.canLoadOlder.value).toBe(true);
    expect(events.busy.value).toBe(false);
  });

  it("starts over for another episode", async () => {
    const d = ref<EpisodeDetail | null>(detail(range(901, 1000), 1_000, "c1"));
    const events = useEpisodeEvents(missionId, d);
    d.value = detail(range(1, 3), 3, null, "ep2");
    await Promise.resolve();
    expect(events.shown.value).toHaveLength(3);
    expect(events.canLoadOlder.value).toBe(false);
  });
});
