import { describe, expect, it } from "vite-plus/test";
import { busyProcesses } from "./conditions.ts";

const ps = [
  "    1     0   0.1 /sbin/launchd",
  "  100     1   0.0 /bin/zsh -c cd qa-r154 && mix test apps/x",
  "  200   100   0.0 claude agent running playwright test notes",
  "  300   100   0.5 node crawl-runner",
  "  400     1  35.2 /opt/mise/bin/beam.smp -- mix test apps/cadence_web",
  "  500     1   0.2 /usr/bin/beam.smp -- mix test idle",
  "  600     1  80.0 node playwright test e2e/a.spec.ts",
  "  700   300  60.0 node playwright test crawl",
].join("\n");

describe("busyProcesses", () => {
  it("ignores shells, idle processes and the crawl's own lineage; reports real runners", () => {
    const busy = busyProcesses(ps, [], 300);
    expect(busy.map((line) => line.split(" ")[0])).toEqual(["400", "600"]);
    expect(busyProcesses(ps, [], 700).map((line) => line.split(" ")[0])).toEqual(["400", "600"]);
  });

  it("ignores an agent shell that only mentions a runner", () => {
    expect(busyProcesses("  100     1   0.0 /bin/zsh -c mix test x", [], 999)).toEqual([]);
  });

  it("ignores the crawl's own command fragments", () => {
    expect(busyProcesses(ps, ["apps/cadence_web"], 300).map((l) => l.split(" ")[0])).toEqual([
      "600",
    ]);
  });
});
