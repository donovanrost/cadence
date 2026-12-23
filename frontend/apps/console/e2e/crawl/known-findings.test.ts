import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { fileURLToPath } from "node:url";
import { describe, expect, it } from "vite-plus/test";
import {
  CRAWL_KNOWN,
  forCondition,
  forViewport,
  unknownVisits,
  type CrawlKnown,
} from "./known-findings.ts";

const entry: CrawlKnown = {
  finding: "QA-1",
  visit: "ops.now",
  persona: "orgAdmin",
  class: "ops",
  check: "warmReady",
  ceiling: 1,
};

describe("known findings", () => {
  it("applies an entry only on the viewport it was measured on", () => {
    const phone: CrawlKnown = { ...entry, viewport: "phone" };
    expect(forViewport([entry, phone], "desktop")).toEqual([entry]);
    expect(forViewport([entry, phone], "phone")).toEqual([phone]);
  });

  it("applies an aged entry only when the run's condition is aged (BUG-ORCH-5)", () => {
    const aged: CrawlKnown = { ...entry, visit: "ops.aged-only", history: "aged" };
    expect(forCondition([entry, aged], false)).toEqual([entry]);
    expect(forCondition([entry, aged], true)).toEqual([entry, aged]);
    // Prepare asks about the entries of its condition: a fresh inventory lacks the aged visit.
    const fresh = [{ id: "ops.now", persona: "orgAdmin" }];
    expect(unknownVisits(forCondition([entry, aged], false), fresh)).toEqual([]);
    expect(unknownVisits(forCondition([entry, aged], true), fresh)).toEqual([aged]);
  });

  it("name an existing finding in the audit ledger while the ledger exists", () => {
    const root = join(dirname(fileURLToPath(import.meta.url)), "../../../../..");
    const audit = [join(root, "docs/qa/AUDIT.md")].find((file) => existsSync(file));
    if (audit === undefined) return;
    const text = readFileSync(audit, "utf8");
    for (const known of CRAWL_KNOWN) {
      expect(known.finding, known.visit).toMatch(/^QA-(MS)?\d+$/);
      expect(text, `${known.finding} is in AUDIT.md`).toContain(`## ${known.finding}:`);
    }
  });

  it("holds no QA-5002 or QA-9401 entry: every detail tab reads by SCID (R94) and the alarm tabs read the point's data from one context (R120)", () => {
    expect(CRAWL_KNOWN.filter((k) => k.finding === "QA-5002")).toEqual([]);
    expect(CRAWL_KNOWN.filter((k) => k.finding === "QA-9401")).toEqual([]);
    // QA-MS301 (the header shift) is fixed: no entry of it remains.
    expect(CRAWL_KNOWN.filter((k) => k.finding === "QA-MS301")).toEqual([]);
  });

  it("an entry whose visit is not in the inventory is found, so prepare fails", () => {
    expect(unknownVisits([entry], [{ id: "ops.now", persona: "orgAdmin" }])).toEqual([]);
    expect(unknownVisits([entry], [{ id: "ops.now", persona: "operator" }])).toEqual([entry]);
    expect(unknownVisits([entry], [])).toEqual([entry]);
  });
});
