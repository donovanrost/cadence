import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import { fleetOf, layoutOf, spacecraftRow } from "./fixtures.test-support.ts";
import { applyFleetPush, fleetPushReader, type FleetPush } from "./live.ts";

const snapshot = fleetOf([spacecraftRow(1), spacecraftRow(2), spacecraftRow(3)]);

function push(seq: number, overrides: Partial<FleetPush> = {}): FleetPush {
  const { spacecraft, ...envelope } = snapshot;
  return {
    ...envelope,
    seq,
    full: seq === 1,
    heard: {},
    removed: [],
    layout: seq === 1 ? spacecraft.map(layoutOf) : [],
    ...overrides,
  };
}

describe("fleet push", () => {
  it("decodes layout rows, heard and removed, and carries no row bodies", () => {
    const body = { ...push(2), heard: { "spacecraft-earendil-001": "2026-11-08T02:41:20Z" } };
    expect(decode(fleetPushReader, body).ok).toBe(true);
    expect(decode(fleetPushReader, { ...body, heard: { x: "not a time" } }).ok).toBe(false);
    expect(decode(fleetPushReader, { ...body, layout: [{ id: "x" }] }).ok).toBe(false);
    const old = { ...body, layout: undefined, spacecraft: snapshot.spacecraft };
    expect(decode(fleetPushReader, old).ok).toBe(false);
  });

  it("takes a snapshot, and a delta or a heartbeat that follows the last seq", () => {
    expect(applyFleetPush(0, push(1))).toEqual({ ok: true, seq: 1 });
    expect(applyFleetPush(1, push(2))).toEqual({ ok: true, seq: 2 });
    expect(applyFleetPush(1, push(2, { layout: [layoutOf(spacecraftRow(2))] }))).toEqual({
      ok: true,
      seq: 2,
    });
  });

  it("takes a full snapshot at a lower seq than the last (the source restarted: seq starts over)", () => {
    expect(applyFleetPush(9, push(1))).toEqual({ ok: true, seq: 1 });
  });

  it("asks to resubscribe on a seq gap, a delta before any snapshot, or inconsistent counts", () => {
    expect(applyFleetPush(1, push(3))).toEqual({ ok: false, reason: "gap" });
    expect(applyFleetPush(0, push(2))).toEqual({ ok: false, reason: "gap" });
    const counts = { ...snapshot.counts, nominal: 1 };
    expect(applyFleetPush(1, push(2, { counts }))).toEqual({ ok: false, reason: "inconsistent" });
    expect(applyFleetPush(0, push(1, { counts }))).toEqual({ ok: false, reason: "inconsistent" });
  });
});
