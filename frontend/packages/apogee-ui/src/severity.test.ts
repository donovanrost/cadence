import { describe, expect, it } from "vite-plus/test";
import { SEVERITY_FILL, SEVERITY_STATE, SEVERITY_WORD } from "./status.ts";

describe("severity words", () => {
  it("maps each severity to its tone and word", () => {
    expect(SEVERITY_STATE).toEqual({
      critical: "crit",
      caution: "caution",
      nominal: "nominal",
      info: "neutral",
    });
    expect(SEVERITY_WORD).toEqual({
      critical: "Critical",
      caution: "Caution",
      nominal: "Nominal",
      info: "Info",
    });
    expect(Object.keys(SEVERITY_FILL)).toEqual(Object.keys(SEVERITY_WORD));
  });
});
