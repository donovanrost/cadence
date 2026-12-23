import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api";
import { previewReader } from "./actions.ts";
import { alarmPoints, appHolds, checkTitle, modelHolds, whyPlaceholder } from "./holds.ts";
import { blockingReason } from "./itemLines.ts";

/** Fixtures: ux U43 (limits HOLD) and U40 (archive HOLDs); domain's details {point_id, …}. */
function preview(items: readonly object[], action: "update" | "delete" = "update") {
  const r = decode(previewReader, {
    verdict: items.length > 0 ? "hold" : "go",
    diffs: [{ kind: "limit_definition", entity_id: "ld_1", action }],
    checks: [{ key: "compatibility", verdict: items.length > 0 ? "hold" : "go", items }],
    effects: [],
  });
  if (!r.ok) throw new Error(JSON.stringify(r.error));
  return r.value;
}
const alarm = {
  kind: "limit_definition",
  entity_id: "ld_1",
  reason: "limit_alarm_active",
  sentence: "EPS.VBAT has a red-limit alarm raised now. …",
  details: { point_id: "EPS.VBAT", limit_set_name: "DEFAULT", severity: "red", episode_id: "e1" },
};

describe("acknowledgeable HOLDs (U40, U43)", () => {
  it("names what to justify for one HOLD, by what the change does", () => {
    expect(whyPlaceholder(preview([alarm]))).toBe("Why it's safe to change them while it's raised");
    expect(whyPlaceholder(preview([alarm], "delete"))).toBe("Why it's safe to clear it");
    expect(
      whyPlaceholder(preview([{ kind: "spacecraft", reason: "spacecraft_passes_booked" }])),
    ).toBe("Why the passes stay booked");
  });

  it("uses one placeholder for several, and none without HOLDs or for a blocking one", () => {
    const booked = { kind: "spacecraft", reason: "spacecraft_passes_booked" };
    expect(whyPlaceholder(preview([alarm, booked]))).toBe(
      "Why it's safe to apply despite these holds",
    );
    expect(whyPlaceholder(preview([]))).toBeNull();
    expect(
      whyPlaceholder(
        preview([{ kind: "spacecraft", reason: "spacecraft_commands_waiting", blocking: true }]),
      ),
    ).toBeNull();
  });

  it("lists each alarmed point once for 'Open in Alarms'", () => {
    expect(alarmPoints(preview([alarm, alarm]))).toEqual(["EPS.VBAT"]);
  });
});

describe("telemetry_app_not_installed (U63, domain e587668da)", () => {
  const hold = {
    kind: "spacecraft",
    entity_id: "sc_1",
    spacecraft_count: 1_200,
    spacecraft_sample: [
      { id: "sc_2", name: "EARENDIL-002" },
      { id: "sc_1", name: "EARENDIL-001" },
    ],
    reason: "telemetry_app_not_installed",
    blocking: true,
    sentence:
      "Telemetry can't be turned on for 4 spacecraft: the telemetry app isn't installed on them. Install the app in Setup › Apps first.",
    details: { app_key: "telemetry_decom", app_name: "Telemetry decom" },
  };

  it("blocks Apply with the server's sentence and links to the app's page", () => {
    const p = preview([hold]);
    expect(blockingReason(p)).toBe(`Can't apply yet: ${hold.sentence}`);
    expect(appHolds(p)).toEqual([
      {
        appKey: "telemetry_decom",
        appName: "Telemetry decom",
        spacecraftCount: 1_200,
        // By name, whatever order the server sent.
        spacecraftSample: [
          { id: "sc_1", name: "EARENDIL-001" },
          { id: "sc_2", name: "EARENDIL-002" },
        ],
      },
    ]);
  });

  it("never shows an id for a craft the server sent without a name (#237)", () => {
    const lone = {
      ...hold,
      spacecraft_count: undefined,
      spacecraft_sample: undefined,
      entity_name: undefined,
      entity_id: "sc_9",
    };
    expect(appHolds(preview([lone]))[0]).toMatchObject({
      spacecraftCount: 1,
      spacecraftSample: [{ id: "sc_9", name: "Unknown spacecraft" }],
    });
  });

  it("adds up the craft of several items for one app, and names a lone entity", () => {
    const one = {
      ...hold,
      spacecraft_count: undefined,
      spacecraft_sample: undefined,
      entity_name: "EARENDIL-009",
      entity_id: "sc_9",
    };
    const other = {
      ...hold,
      spacecraft_count: 3,
      spacecraft_sample: [{ id: "sc_3", name: "EARENDIL-003" }],
    };
    expect(appHolds(preview([one, other]))).toEqual([
      {
        appKey: "telemetry_decom",
        appName: "Telemetry decom",
        spacecraftCount: 4,
        spacecraftSample: [
          { id: "sc_3", name: "EARENDIL-003" },
          { id: "sc_9", name: "EARENDIL-009" },
        ],
      },
    ]);
  });

  it("titles a check that holds only this reason, and not a mixed one", () => {
    const p = preview([hold]);
    expect(checkTitle(p.checks[0]?.items ?? [])).toBe("Telemetry app not installed");
    const mixed = preview([hold, alarm]);
    expect(checkTitle(mixed.checks[0]?.items ?? [])).toBeNull();
  });

  it("links nothing without an app key", () => {
    expect(appHolds(preview([{ ...hold, details: {} }]))).toEqual([]);
  });
});

describe("mission_model_not_approved (U65, domain's gate)", () => {
  const hold = (rev: string, number: number | null) => ({
    kind: "catalog_compatibility",
    entity_id: "sc_1",
    reason: "mission_model_not_approved",
    blocking: true,
    sentence:
      "Catalog rev 4 isn't approved yet, so 499 spacecraft can't move to it. An org admin approves it in Setup › Catalog first.",
    spacecraft_count: 2,
    details: {
      catalog_database_id: "db-1",
      catalog_revision_id: "cr-4",
      catalog_revision_number: number,
      mission_model_revision_id: rev,
    },
  });

  it("titles the check and links each revision once ('Open rev 4')", () => {
    const p = preview([hold("mm-4", 4), hold("mm-4", 4), hold("mm-5", null)]);
    expect(checkTitle(p.checks[0]?.items ?? [])).toBe("Catalog revision not approved");
    expect(modelHolds(p)).toEqual([
      { revisionId: "mm-4", catalogRevisionNumber: 4 },
      { revisionId: "mm-5", catalogRevisionNumber: null },
    ]);
    expect(blockingReason(p)).toBe(
      "Can't apply yet: Catalog rev 4 isn't approved yet, so 499 spacecraft can't move to it. An org admin approves it in Setup › Catalog first.",
    );
  });

  it("reads an unknown reason as a diagnostic, not a failure", () => {
    const p = preview([{ kind: "limit_definition", entity_id: "x", reason: "brand_new_reason" }]);
    expect(p.checks[0]?.items[0]?.reason).toEqual({ unrecognized: "brand_new_reason" });
    expect(modelHolds(p)).toEqual([]);
  });
});

describe("scid_shared_in_organization (U81 §1, domain fbc2ae00c)", () => {
  const scid = (mission: object | null, missionCount: number) => ({
    kind: "spacecraft",
    entity_id: "sc-new",
    op_id: null,
    change_id: null,
    reason: "scid_shared_in_organization",
    blocking: false,
    sentence: "Another mission in this organization also flies SCID 42 through KSAT. …",
    details: {
      scid: 42,
      provider_accounts: [
        { id: "acct-ksat", name: "KSAT" },
        { id: "acct-2", name: null },
      ],
      mission,
      mission_count: missionCount,
    },
  });

  it("decodes all four details keys, a null mission and an unnamed account", () => {
    const [item] = preview([scid(null, 2)]).checks[0]?.items ?? [];
    expect(item?.reason).toBe("scid_shared_in_organization");
    expect(item?.details).toMatchObject({
      scid: 42,
      provider_accounts: [
        { id: "acct-ksat", name: "KSAT" },
        { id: "acct-2", name: null },
      ],
      mission: null,
      mission_count: 2,
    });
    const named = preview([scid({ id: "m-b", name: "Bravo" }, 1)]).checks[0]?.items[0];
    expect(named?.details?.mission).toEqual({ id: "m-b", name: "Bravo" });
  });

  it("says 'both' for one other mission, named or folded, and 'these' for two or more", () => {
    const both = "Why it's safe for both spacecraft to use SCID 42";
    expect(whyPlaceholder(preview([scid({ id: "m-b", name: "Bravo" }, 1)]))).toBe(both);
    expect(whyPlaceholder(preview([scid(null, 1)]))).toBe(both);
    expect(whyPlaceholder(preview([scid(null, 3)]))).toBe(
      "Why it's safe for these spacecraft to share SCID 42",
    );
  });

  it("keeps the general placeholder for two or more holds", () => {
    expect(whyPlaceholder(preview([scid({ id: "m-b", name: "Bravo" }, 1), scid(null, 2)]))).toBe(
      "Why it's safe to apply despite these holds",
    );
  });
});

describe("spacecraft_name_exists (QA-5004, DEC-T5-5)", () => {
  const exists = (archived: boolean) => ({
    kind: "spacecraft",
    entity_id: "sc-new",
    op_id: null,
    change_id: null,
    reason: "spacecraft_name_exists",
    blocking: false,
    sentence: "Another spacecraft in this mission is named VEGA-12 (SCID 1023).",
    details: {
      name: "VEGA-12",
      existing: { id: "sc-old", name: "VEGA-12", scid: 1023, archived, in_set: false },
      also: 0,
    },
  });

  it("decodes the other craft's Name and SCID and words the acknowledgement", () => {
    const p = preview([exists(false)]);
    const item = p.checks[0]?.items[0];
    expect(item?.reason).toBe("spacecraft_name_exists");
    expect(item?.details?.existing).toEqual({
      id: "sc-old",
      name: "VEGA-12",
      scid: 1023,
      archived: false,
      in_set: false,
    });
    expect(blockingReason(p)).toBeNull();
    expect(whyPlaceholder(p)).toBe("Why the same name is intended");
  });
});
