import { describe, expect, it } from "vite-plus/test";
import { conditionOf, isProductionDocument, quietOf } from "./conditions.ts";
import { limitsFor, loadTargets, validateTargets } from "./targets.ts";

describe("targets.json", () => {
  it("validates the real file and carries its version and hash", () => {
    const loaded = loadTargets();
    expect(validateTargets(loaded.targets)).toEqual([]);
    expect(loaded.sha256).toMatch(/^[0-9a-f]{64}$/);
    expect(loaded.version).toBeGreaterThan(0);
  });

  it("names a missing key", () => {
    const { targets } = loadTargets();
    const broken = JSON.parse(JSON.stringify(targets)) as { screen: Record<string, unknown> };
    delete broken.screen["boot_ms"];
    expect(validateTargets(broken)).toEqual(["screen.boot_ms is not a number"]);
    expect(validateTargets({})).toEqual(["no `screen` object"]);
  });

  it("reads limits by class and condition from the file, never from a constant", () => {
    const { targets } = loadTargets();
    const ops = limitsFor(targets, "ops", "reference");
    expect(ops.warmReady).toBe(targets.screen.warm_ready_p95_ms.reference.ops);
    expect(limitsFor(targets, "ops", "stress").warmReady).toBe(
      targets.screen.warm_ready_p95_ms.stress.ops,
    );
    expect(ops.serverAllowance).toBe(ops.warmReady - targets.screen.browser_allowance_ms);
    expect(ops.coldReady).toBe(targets.screen.cold_ready_p95_ms.ops);
  });
});

describe("conditions", () => {
  const { targets } = loadTargets();
  it("is stress from the stress fleet size and reference below; an override wins", () => {
    expect(conditionOf({ spacecraftCount: 500 }, targets, null)).toBe("reference");
    expect(conditionOf({ spacecraftCount: 1000 }, targets, null)).toBe("stress");
    expect(conditionOf({ spacecraftCount: 500 }, targets, "stress")).toBe("stress");
    expect(conditionOf(null, targets, null)).toBe("reference");
  });

  it("recognises the production document and a dev one", () => {
    expect(
      isProductionDocument(
        '<script type="module" crossorigin src="/console/assets/index-a1.js"></script>',
      ),
    ).toBe(true);
    expect(isProductionDocument('<script type="module" src="/@vite/client"></script>')).toBe(false);
  });

  it("is quiet below a quarter of the cores and with nothing else running", () => {
    expect(quietOf(1.5, 8, []).quiet).toBe(true);
    expect(quietOf(2.5, 8, []).quiet).toBe(false);
    expect(quietOf(0.5, 8, ["mix test"]).quiet).toBe(false);
  });
});
