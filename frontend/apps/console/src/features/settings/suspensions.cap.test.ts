import { describe, expect, it } from "vite-plus/test";
import { decoders as d } from "@/api";
import { confirmLabel, suspendLead, suspensionsOf } from "./suspensions.ts";

/** QA-2416 (R127): more grants than the list cap still read, and the words count all of them. */

const grant = (i: number) => ({
  id: `g-${i}`,
  mission: { id: "m-1", name: "EARENDIL" },
  service: { id: `svc-${i}`, name: `Service ${i}` },
  allowed_actions: ["plan"],
  valid_until: "2026-12-19T06:40:00Z",
});
const read = (n: number) =>
  suspensionsOf({
    kind: "conflict",
    code: "approval_tightening_suspends_grants",
    message: "x",
    details: { grants: Array.from({ length: n }, (_, i) => grant(i)), digest: "d1" },
  });

describe("suspended grants past their cap", () => {
  it("reads the first 5000 and keeps the count of the rest", () => {
    const s = read(5_003);
    expect(s?.grants).toHaveLength(5_000);
    expect(d.omittedOf(s?.grants ?? [])).toBe(3);
  });
  it("says how many the save suspends in all, not only the ones read", () => {
    const s = read(5_003);
    if (!s) throw new Error("unread");
    expect(suspendLead(s, false)).toContain("suspends 5,003 automation grants");
    expect(confirmLabel(s)).toBe("Save and suspend 5,003 grants");
  });
});
