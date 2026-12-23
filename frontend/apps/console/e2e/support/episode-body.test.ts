import { describe, expect, it } from "vite-plus/test";
import { detailBody, lifecycleEpisode } from "./episode-body.ts";

type Decode = (reader: unknown, body: unknown) => { ok: boolean; error?: { message: string } };

/**
 * The episode fixture the lifecycle and Investigate specs route is read by the console's strict
 * reader: a field the server added and the fixture lacks drops the episode from the screen, and the
 * specs then fail far from the cause (QA-MS3b02: R132's `events_total` and two more).
 */
describe("the routed alarm episode", () => {
  it("is a detail the console's reader accepts", async () => {
    // Variable specifiers: this file belongs to the Node e2e project, which must not compile the app.
    const decodeSpec = "../../src/api/decode.ts";
    const readerSpec = "../../src/features/alarms/api/episodes.ts";
    const { decode } = (await import(/* @vite-ignore */ decodeSpec)) as { decode: Decode };
    const { episodeDetail } = (await import(/* @vite-ignore */ readerSpec)) as {
      episodeDetail: unknown;
    };
    const events = [
      { id: "event_qa_1", kind: "raised", actor: null, at: "2026-11-08T22:55:20Z", payload: {} },
    ];
    const r = decode(episodeDetail, detailBody(lifecycleEpisode(), events));
    expect(r.ok ? "" : (r.error?.message ?? "rejected")).toBe("");
  });
});
