import { computed, effectScope, shallowRef, watch } from "vue";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { scid, spacecraftId, stationId } from "@/api/index.ts";
import type { Pass } from "./api/index.ts";
import { passGantt, passStatus } from "./gantt.ts";
import { lastTransition, transitionTimes, usePassClock } from "./passClock.ts";

const T0 = Date.parse("2026-11-09T02:00:00Z");
const MIN = 60_000;
const at = (offsetMs: number) => new Date(T0 + offsetMs).toISOString();
/** A booked pass: the two times its status reads, and the fields the schedule is drawn from. */
const pass = (id: string, start: number, end: number): Pass => ({
  id,
  kind: "contact",
  booked: undefined,
  scheduled_contact_id: undefined,
  state: "confirmed",
  pass_phase: "scheduled",
  delivery_state: "pending",
  spacecraft_id: spacecraftId("sc-312"),
  spacecraft: { id: spacecraftId("sc-312"), name: "EARENDIL-312", scid: scid(312) },
  station: { ref: "SVL", id: stationId("gs-svl"), code: "SVB", name: "Svalbard" },
  antenna: null,
  starts_at: at(start),
  ends_at: at(end),
  uplink_capable: null,
  source: { provider: "p", provider_name: "Simulator", synthetic: false },
  max_elevation_deg: null,
  elevation_source: null,
  predicted_pass_id: null,
  plan: null,
  requirement: undefined,
  ended_by: null,
  replaced_by: null,
  booking_evidence: null,
  attested_by: null,
  uplink_confirmed: null,
  attention: null,
  attentions: undefined,
  uplink_readiness: null,
  provider_revision: null,
  releasable: undefined,
  off_plan: undefined,
  provider_changes: undefined,
  contact_action: undefined,
  contact_ended: undefined,
  incomplete_at_end: undefined,
  scid_mismatch: undefined,
  window_moves: undefined,
  listener_overlap: undefined,
  telemetry_stored: undefined,
});

describe("the pass clock (QA-2407)", () => {
  it("reads the same status at the last transition as at any later instant before the next", () => {
    const passes = [
      pass("a", -30 * MIN, -10 * MIN),
      pass("b", -5 * MIN, 5 * MIN),
      pass("c", 20 * MIN, 28 * MIN),
    ];
    const times = transitionTimes(passes);
    for (let t = T0 - 40 * MIN; t <= T0 + 40 * MIN; t += 7_000) {
      const settled = lastTransition(times, t);
      for (const p of passes) expect(passStatus(p, settled)).toBe(passStatus(p, t));
      // "Ahead" (a start still to come) reads the same too.
      for (const p of passes)
        expect(Date.parse(p.starts_at) > settled).toBe(Date.parse(p.starts_at) > t);
    }
  });

  it("is 0 before the first transition, and the instant after a pass ends is its own", () => {
    const times = transitionTimes([pass("a", 10 * MIN, 20 * MIN)]);
    expect(lastTransition(times, T0)).toBe(0);
    expect(lastTransition(times, T0 + 20 * MIN)).toBe(T0 + 10 * MIN);
    expect(lastTransition(times, T0 + 20 * MIN + 1)).toBe(T0 + 20 * MIN + 1);
  });

  describe("on the shared 1 Hz clock", () => {
    beforeEach(() => {
      vi.useFakeTimers();
      vi.setSystemTime(T0);
    });
    afterEach(() => {
      vi.useRealTimers();
    });

    it("builds the schedule when a pass starts or ends, not each second", async () => {
      const passes = shallowRef([pass("a", 30_000, 90_000), pass("b", 5 * MIN, 8 * MIN)]);
      const scope = effectScope();
      let built = 0;
      const gantt = scope.run(() => {
        const clock = usePassClock(passes);
        return computed(() => {
          built += 1;
          return passGantt(passes.value, () => null, clock.statusAt.value);
        });
      });
      expect(gantt?.value.bars.map((b) => b.kind)).toEqual(["scheduled", "scheduled"]);
      expect(built).toBe(1);
      // 25 s: no pass has started or ended, 25 ticks of the clock.
      await vi.advanceTimersByTimeAsync(25_000);
      expect(gantt?.value.bars).toHaveLength(2);
      expect(built).toBe(1);
      // 95 s: pass a has ended (one rebuild for it, however many ticks passed).
      await vi.advanceTimersByTimeAsync(70_000);
      expect(gantt?.value.bars.map((b) => b.kind)).toEqual(["done", "scheduled"]);
      expect(built).toBe(2);
      // The next 3 minutes hold no transition.
      await vi.advanceTimersByTimeAsync(180_000);
      expect(gantt?.value.bars).toHaveLength(2);
      expect(built).toBe(2);
      scope.stop();
    });

    it("moves the now line on a coarse step, not each second", async () => {
      const scope = effectScope();
      let moves = 0;
      scope.run(() => {
        const clock = usePassClock(shallowRef<Pass[]>([]));
        watch(clock.line, () => (moves += 1), { flush: "sync" });
      });
      await vi.advanceTimersByTimeAsync(30_000);
      // 30 one-second ticks, 3 ten-second steps.
      expect(moves).toBe(3);
      scope.stop();
    });
  });

  it("derives the schedule of 1,000 and 2,000 passes in a frame (client CPU, a loaded laptop)", () => {
    for (const size of [1_000, 2_000]) {
      const passes = Array.from({ length: size }, (_, i) =>
        pass(`p${i}`, (i % 300) * MIN - 100 * MIN, (i % 300) * MIN - 92 * MIN),
      );
      const start = performance.now();
      const times = transitionTimes(passes);
      const settled = lastTransition(times, T0);
      passGantt(passes, () => null, settled);
      expect(performance.now() - start).toBeLessThan(200);
    }
  });
});
