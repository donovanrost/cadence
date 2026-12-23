import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/decode.ts";
import { invalidateHint, maxScopeIds } from "./invalidateHint.ts";

describe("invalidateHint", () => {
  it("reads a hint without scopes (an older server, or nothing scoped)", () => {
    const result = decode(invalidateHint, { resources: ["alarms"] });
    expect(result.ok && result.value.scopes).toBeUndefined();
    expect(result.ok && result.value.resources).toEqual(["alarms"]);
  });

  it("reads the scopes of telemetry and commanding", () => {
    const result = decode(invalidateHint, {
      resources: ["commanding", "telemetry"],
      scopes: {
        telemetry: { spacecraft_ids: ["sc-1", "sc-2"] },
        commanding: { command_group_ids: ["cg-9"] },
      },
    });
    expect(result.ok).toBe(true);
    if (!result.ok) return;
    expect(result.value.scopes?.telemetry?.spacecraft_ids).toEqual(["sc-1", "sc-2"]);
    expect(result.value.scopes?.commanding?.command_group_ids).toEqual(["cg-9"]);
  });

  it("reads an empty scopes object: every resource is unscoped", () => {
    const result = decode(invalidateHint, { resources: ["telemetry"], scopes: {} });
    expect(result.ok && result.value.scopes?.telemetry).toBeUndefined();
  });

  it("refuses a malformed scope instead of guessing", () => {
    expect(decode(invalidateHint, { resources: [], scopes: { telemetry: {} } }).ok).toBe(false);
    expect(
      decode(invalidateHint, {
        resources: ["telemetry"],
        scopes: { telemetry: { spacecraft_ids: Array.from({ length: maxScopeIds + 1 }, String) } },
      }).ok,
    ).toBe(false);
  });
});
