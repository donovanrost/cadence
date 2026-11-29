import { describe, expect, it } from "vite-plus/test";
import { missionId, pointId, spacecraftId } from "@/api/index.ts";
import { observationsPath, validities, type ObservationsKey } from "./api.ts";
import { observation } from "./fixtures.ts";
import { effectiveView, realmTag, receiptDelayWords, revisionWords, valueWords } from "./words.ts";

describe("raw observation words (#695)", () => {
  it("says what the charts use, and what a row was recorded as when that differs", () => {
    expect(effectiveView(observation())).toEqual({
      state: "nominal",
      word: "In the charts",
      recorded: null,
    });
    expect(effectiveView(observation({ effective: "not_selected" }))).toEqual({
      state: "off",
      word: "Not in the charts: replaced by a decision",
      recorded: "Recorded as canonical",
    });
    expect(effectiveView(observation({ validity: "conflict", effective: "conflict" }))).toEqual({
      state: "caution",
      word: "Not in the charts: conflicts with another record",
      recorded: null,
    });
    expect(effectiveView(observation({ effective: { unrecognized: "quarantined" } })).word).toBe(
      "Quarantined",
    );
  });

  it("never says limits: limit checks ran at ingest and a later mark doesn't undo them", () => {
    for (const e of [...validities, "not_selected"] as const)
      expect(effectiveView(observation({ effective: e })).word).not.toMatch(/limit/i);
  });

  it("states the receipt delay neutrally, never as late, and only with a generation time", () => {
    expect(receiptDelayWords(observation())).toBe("+19s after generation");
    expect(receiptDelayWords(observation({ receipt_delay_ms: 400 }))).toBe("+0s after generation");
    expect(
      receiptDelayWords(observation({ generation_time: null, receipt_delay_ms: null })),
    ).toBeNull();
  });

  it("words the value's state, the revision and a non-flight realm", () => {
    expect(valueWords(observation(), "V")).toBe("23.4 V");
    expect(
      valueWords(
        observation({ engineering_value: { state: "limited", text: null, format: null } }),
        "V",
      ),
    ).toBe("Too large to show here");
    expect(revisionWords(observation({ revision: null }))).toBe("Not stored");
    expect(revisionWords(observation())).toBe("rev 3");
    expect(realmTag(observation())).toBeNull();
    expect(realmTag(observation({ realm: "replay" }))).toBe("REPLAY");
  });
});

describe("observationsPath", () => {
  const key: ObservationsKey = {
    missionId: missionId("m-1"),
    pointId: pointId("EPS.VBAT"),
    spacecraftId: spacecraftId("sc-1"),
    from: "2026-12-01T09:00:00.000Z",
    to: "2026-12-01T10:00:00.000Z",
    axis: "receipt",
    validity: validities,
  };
  it("sends the window, axis and page size; all validities is the default and isn't sent", () => {
    expect(observationsPath(key, null)).toBe(
      "/missions/m-1/telemetry/points/EPS.VBAT/observations?spacecraft_id=sc-1&from=2026-12-01T09%3A00%3A00.000Z&to=2026-12-01T10%3A00%3A00.000Z&time_axis=receipt&limit=100",
    );
  });
  it("sends a narrowed validity and the cursor", () => {
    expect(observationsPath({ ...key, validity: ["superseded", "conflict"] }, "c2")).toContain(
      "&validity=superseded%2Cconflict&cursor=c2",
    );
  });
});
