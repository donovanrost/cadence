import { describe, expect, it } from "vite-plus/test";
import {
  craftLabel,
  craftName,
  planeCode,
  planeSlotLabel,
  planeWord,
  scidLabel,
  UNKNOWN_SPACECRAFT,
} from "./identity.ts";

describe("identity words", () => {
  it("names a craft, or says it is unknown", () => {
    expect(craftName(" EARENDIL-312 ")).toBe("EARENDIL-312");
    expect(craftName("  ")).toBe(UNKNOWN_SPACECRAFT);
    expect(craftName(null)).toBe("Unknown spacecraft");
    expect(craftName(undefined)).toBe("Unknown spacecraft");
  });
  it("writes the SCID", () => {
    expect(scidLabel(312)).toBe("SCID 312");
    expect(scidLabel(0)).toBe("SCID 0");
    expect(scidLabel(null)).toBeNull();
  });
  it("pairs name and SCID, never a dash", () => {
    expect(craftLabel({ name: "EARENDIL-312", scid: 312 })).toBe("EARENDIL-312 · SCID 312");
    expect(craftLabel({ name: "EARENDIL-312", scid: null })).toBe("EARENDIL-312");
    expect(craftLabel({ name: null, scid: 312 })).toBe("Unknown spacecraft · SCID 312");
    expect(craftLabel({ name: "EARENDIL-312", scid: 312 }, "sentence")).toBe(
      "EARENDIL-312 (SCID 312)",
    );
    expect(craftLabel({ name: null })).toBe("Unknown spacecraft");
  });
  it("writes plane and slot", () => {
    expect(planeCode(2)).toBe("P02");
    expect(planeCode(null)).toBeNull();
    expect(planeWord(12)).toBe("Plane 12");
    expect(planeSlotLabel({ plane: 7, slot: 12 })).toBe("P07 · slot 12");
    expect(planeSlotLabel({ plane: 7, slot: null })).toBe("P07");
    expect(planeSlotLabel({ plane: null, slot: 3 })).toBeNull();
  });
});
