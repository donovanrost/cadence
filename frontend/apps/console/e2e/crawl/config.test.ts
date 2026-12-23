import { describe, expect, it } from "vite-plus/test";
import { crawlEnv, loadPlan } from "./config.ts";

const visit = (persona: "orgAdmin" | "operator", cls: "ops" | "setup") => ({
  persona,
  class: cls,
  kind: "screen" as const,
});

describe("crawlEnv", () => {
  it("defaults to the routine sweep: 1 cold load, 3 warm hops", () => {
    const env = crawlEnv({});
    expect(env).toMatchObject({
      mode: "sweep",
      coldLoads: 1,
      warmLoads: null,
      viewport: "desktop",
      faro: "off",
      confirm: false,
    });
    expect(loadPlan(env, visit("orgAdmin", "ops"))).toMatchObject({
      coldLoads: 1,
      warmLoads: 3,
      escalate: false,
      interact: true,
    });
  });

  it("timing mode takes 3 cold loads for the ops class only (DEC-D1-1)", () => {
    const env = crawlEnv({ CRAWL_MODE: "timing" });
    expect(loadPlan(env, visit("orgAdmin", "ops")).coldLoads).toBe(3);
    expect(loadPlan(env, visit("orgAdmin", "setup")).coldLoads).toBe(1);
  });

  it("the operator takes one warm hop and escalates; an explicit count applies to everyone", () => {
    expect(loadPlan(crawlEnv({}), visit("operator", "ops"))).toMatchObject({
      escalate: true,
      interact: false,
    });
    expect(loadPlan(crawlEnv({ CRAWL_WARM_LOADS: "20" }), visit("operator", "ops"))).toMatchObject({
      warmLoads: 20,
      escalate: false,
    });
  });

  it("refuses a bad count or condition loudly", () => {
    expect(() => crawlEnv({ CRAWL_WARM_LOADS: "0" })).toThrow(/CRAWL_WARM_LOADS/);
    expect(() => crawlEnv({ CRAWL_CONDITION: "huge" })).toThrow(/CRAWL_CONDITION/);
  });
});
