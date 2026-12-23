import { describe, expect, it } from "vite-plus/test";
import { decode, decoders } from "@/api";
import { detailReader, byTemplateReader } from "./requirements.ts";
import { summaryReader } from "./api/summary.ts";
import { reader as supersedesReader } from "./supersedes.ts";
import { grantsReader } from "./grants.ts";
import { activeBody } from "./grant-fixtures.ts";

// QA-2416 (R127): lists that grow with templates, history or grants thin out past their cap.
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
const templateRow = (i: number) => ({
  id: `t${i}`,
  name: `Template ${i}`,
  state: "active",
  version: 1,
  target: null,
  applies_to: "All",
  applies_to_count: 1,
  rule_summary: "daily",
  priority: "normal",
});

describe("planning lists past their cap", () => {
  it("reads the first templates and groups of the summary and counts the rest", () => {
    const r = decode(summaryReader, {
      policy: null,
      coverage: {
        spacecraft_total: 1,
        covered: 1,
        contacts_per_day: null,
        uplink_passes_per_day: null,
      },
      templates: many(1_003, templateRow),
      not_covered: many(502, (i) => ({
        group: "profile",
        label: `P${i}`,
        count: 1,
        suggested_target: null,
      })),
      permissions: [],
    });
    if (!r.ok) throw r.error;
    expect(r.value.templates).toHaveLength(1_000);
    expect(decoders.omittedOf(r.value.templates)).toBe(3);
    expect(r.value.not_covered).toHaveLength(500);
    expect(decoders.omittedOf(r.value.not_covered)).toBe(2);
  });

  it("reads the first versions of a requirement and counts the rest", () => {
    const r = decode(detailReader, {
      id: "r1",
      state: "active",
      version: 1,
      spacecraft: { id: "sc1", name: "EARENDIL-1", scid: 1 },
      template_id: null,
      content: {},
      updated_at: "2026-11-10T01:00:00Z",
      state_changed: null,
      permissions: [],
      versions: many(504, (i) => ({
        version: i + 1,
        created_at: "2026-11-10T01:00:00Z",
        actor: null,
      })),
    });
    if (!r.ok) throw r.error;
    expect(r.value.versions).toHaveLength(500);
    expect(decoders.omittedOf(r.value.versions)).toBe(4);
  });

  it("reads the first templates of a day's counts and counts the rest", () => {
    const r = decode(byTemplateReader, {
      day: "2026-11-14",
      templates: many(1_002, (i) => ({
        template: { id: `t${i}`, name: `T${i}`, state: "active" },
        count: 1,
        active_count: 1,
      })),
    });
    if (!r.ok) throw r.error;
    expect(r.value.templates).toHaveLength(1_000);
    expect(decoders.omittedOf(r.value.templates)).toBe(2);
  });

  it("reads the first superseded drafts and counts the rest", () => {
    const r = decode(supersedesReader, {
      drafts: many(503, (i) => ({
        plan: { id: `p${i}`, version: 1 },
        day: "2026-11-14",
        author: null,
        state: "draft",
      })),
    });
    if (!r.ok) throw r.error;
    expect(r.value.drafts).toHaveLength(500);
    expect(decoders.omittedOf(r.value.drafts)).toBe(3);
  });

  it("reads the first grants and service identities and counts the rest", () => {
    const r = decode(grantsReader, {
      grants: many(505, (i) => ({ ...activeBody, id: `g${i}` })),
      service_identities: many(501, (i) => ({ id: `s${i}`, name: `S${i}`, state: "active" })),
      limits: {
        maximum_horizon_seconds: null,
        maximum_contacts: null,
        maximum_execution_concurrency: null,
      },
      policy_version: 3,
      permissions: ["grants.manage"],
    });
    if (!r.ok) throw r.error;
    expect(r.value.grants).toHaveLength(500);
    expect(decoders.omittedOf(r.value.grants)).toBe(5);
    expect(r.value.service_identities).toHaveLength(500);
    expect(decoders.omittedOf(r.value.service_identities)).toBe(1);
  });
});
