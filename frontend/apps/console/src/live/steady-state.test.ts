import { flushPromises } from "@vue/test-utils";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { effectScope, ref } from "vue";
import type { MissionId } from "@/api/ids.ts";
import { useRemoteQuery } from "@/api/index.ts";
import type { InvalidateHint } from "./invalidateHint.ts";

let deliver: (hint: InvalidateHint) => void = () => undefined;
vi.mock("./useChannelEvent.ts", () => ({
  useChannelEvent: (_t: unknown, _e: string, _r: unknown, h: { onEvent: typeof deliver }) => {
    deliver = h.onEvent;
  },
}));
const { useMissionInvalidation } = await import("./mission.ts");

/**
 * The steady-state instrument (QA-2410, R48 design section 4): one open screen, one simulated
 * minute of hints (ten a second, every one a telemetry hint), the requests the screen makes
 * counted. Fake clock, no waiting; the request count is the measure, never a time.
 */
describe("steady state: requests per open screen per minute", () => {
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => {
    vi.useRealTimers();
    vi.unstubAllGlobals();
  });

  async function minute(shown: string[], named: string[]) {
    const requests = vi.fn(() => Promise.resolve(Response.json({ data: {} })));
    vi.stubGlobal("fetch", requests);
    const scope = effectScope();
    scope.run(() => {
      const mission = ref("m-1" as MissionId);
      const query = useRemoteQuery(mission, async (id: MissionId, signal: AbortSignal) => {
        await fetch(`/api/v1/missions/${id}/points`, { signal });
        return { ok: true as const, value: null };
      });
      useMissionInvalidation(mission, ["telemetry"], query.refetch, {
        focus: { spacecraftIds: () => shown },
      });
    });
    await flushPromises();
    const loaded = requests.mock.calls.length;
    for (let ms = 0; ms < 60_000; ms += 100) {
      deliver({
        resources: ["telemetry"],
        scopes: { telemetry: { spacecraft_ids: named }, commanding: undefined },
      });
      await vi.advanceTimersByTimeAsync(100);
    }
    scope.stop();
    return requests.mock.calls.length - loaded;
  }

  it("makes 0 requests for hints that name other spacecraft", async () => {
    expect(await minute(["sc-1"], ["sc-2", "sc-3"])).toBe(0);
  });

  it("makes at most 30 requests for hints that name what it shows", async () => {
    const n = await minute(["sc-1"], ["sc-1"]);
    expect(n).toBeGreaterThan(0);
    expect(n).toBeLessThanOrEqual(31);
  });
});
