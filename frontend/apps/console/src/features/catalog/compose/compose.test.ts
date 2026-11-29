import { describe, expect, it } from "vite-plus/test";
import { decode, type ApiError } from "@/api/index.ts";
import { compositionOp } from "./api.ts";
import {
  compositionFieldCodes,
  compositionFindings,
  invalidOpFieldErrors,
  type CompositionFieldError,
} from "./findings.ts";
import { placeHint, placeText, toMount } from "./place.ts";
import {
  checkVerdict,
  checkWords,
  COMPOSE_FORBIDDEN,
  fieldErrorWords,
  placeCell,
  readFailureWords,
} from "./words.ts";

const rev = (name: string | null, number: number) => ({
  id: `rev-${number}`,
  number,
  database: { name },
});
const names = (id: string) =>
  ({ "layer-bus": "Bus catalog rev 4", "layer-pl": "Payload catalog rev 2" })[id] ?? null;

describe("places (#545): absolute on the wire, without the slash on screen", () => {
  it("adds the slash when sending and drops a trailing one; empty is the top", () => {
    expect(toMount("payload/eps")).toBe("/payload/eps");
    expect(toMount("/payload/eps/")).toBe("/payload/eps");
    expect(toMount("  ")).toBe("/");
    expect(placeText("/payload/eps")).toBe("payload/eps");
    expect(placeCell("/")).toBe("At the top · its names stay as they are");
  });
  it("hints at the server's documented grammar and depth, nothing more", () => {
    expect(placeHint("payload/eps")).toBeNull();
    expect(placeHint("a/b/c/d")).toBeNull();
    expect(placeHint("a/b/c/d/e")).toBe("too_deep");
    expect(placeHint("pay load")).toBe("invalid");
    expect(placeHint("a/../b")).toBe("invalid");
  });
  it("builds the create op with the places as sent", () => {
    expect(compositionOp([{ layerId: "layer-bus", mount: "/" }])).toEqual({
      kind: "mission_model_composition",
      action: "create",
      document: { imported_layers: [{ layer_id: "layer-bus", mount: "/" }] },
    });
  });
});

/** A preview answer in the contract's shape, with the composition items in a check. */
const preview = (items: unknown[]) => ({
  checks: [{ key: "validation", verdict: "no_go", items }],
});

describe("composition findings in the preview", () => {
  it("reads a collision against a catalog and against the top's names, a re-key and a compile NO-GO", () => {
    const r = decode(
      compositionFindings,
      preview([
        {
          kind: "mission_model_composition",
          reason: "mm_mount_collision",
          details: {
            layer: "layer-pl",
            mount: "/payload",
            against: {
              kind: "layer",
              layer_id: "layer-pw",
              mount: "/payload/power",
              catalog_revision: rev("Power", 3),
            },
          },
        },
        {
          kind: "mission_model_composition",
          reason: "mm_mount_collision",
          details: {
            layer: "layer-pl",
            mount: "/EPS",
            against: {
              kind: "primary_name",
              name: "EPS",
              layer_id: "layer-bus",
              catalog_revision: rev("Bus", 4),
            },
          },
        },
        {
          kind: "mission_model_composition",
          reason: "mm_rekey",
          details: {
            layer: "layer-bus",
            from: "/",
            to: "/bus",
            compositions_count: 2,
            identities_count: 1240,
            identities: [{ kind: "parameter", from_name: "EPS.VBAT", to_name: "bus.EPS.VBAT" }],
          },
        },
        {
          kind: "mission_model_composition",
          reason: "mm_compile_no_go",
          details: { code: "MM_X", layer: null },
        },
        { kind: "spacecraft", reason: "telemetry_disabled", details: {} },
      ]),
    );
    if (!r.ok) throw new Error(r.error.message);
    const words = r.value.checks.map((c) => checkWords(c, names));
    expect(words).toEqual([
      "Payload catalog rev 2 at payload overlaps Power catalog rev 3 at payload/power. Give one of them a place that doesn't contain the other.",
      "Payload catalog rev 2 at EPS clashes with the name EPS in Bus catalog rev 4, which sits at the top. Choose another place.",
      "Moving Bus catalog rev 4 from the top to bus renames 1,240 names used by 2 compositions in use. Dashboards, alarms and limits that use the old names don't follow.",
      "Cadence can't build a model from this combination of catalogs. Change the catalogs or their places.",
    ]);
    expect(r.value.checks.map(checkVerdict)).toEqual(["no_go", "no_go", "hold", "no_go"]);
  });

  it("keeps an item whose details it can't read, with the server's sentence", () => {
    const r = decode(
      compositionFindings,
      preview([{ reason: "mm_rekey", sentence: "Server says so.", details: { layer: 1 } }]),
    );
    if (!r.ok) throw new Error(r.error.message);
    expect(r.value.checks).toEqual([{ reason: "unreadable", sentence: "Server says so." }]);
    expect(checkWords(r.value.checks[0] ?? { reason: "unreadable", sentence: null }, names)).toBe(
      "Server says so.",
    );
  });

  it("says a catalog Cadence can't name, never its id (#1278: no catalog revision names it)", () => {
    const r = decode(
      compositionFindings,
      preview([
        {
          reason: "mm_mount_collision",
          details: {
            layer: "layer-pl",
            mount: "/payload",
            against: {
              kind: "layer",
              layer_id: "layer-x",
              mount: "/payload/x",
              catalog_revision: null,
            },
          },
        },
      ]),
    );
    if (!r.ok) throw new Error(r.error.message);
    const words = checkWords(r.value.checks[0] ?? { reason: "unreadable", sentence: null }, names);
    expect(words).toContain("overlaps a catalog Cadence can't name at payload/x");
    expect(words).not.toContain("layer-x");
  });

  it("names the catalog for a compile NO-GO on one catalog", () => {
    expect(
      checkWords({ reason: "mm_compile_no_go", details: { code: "X", layer: "layer-pl" } }, names),
    ).toBe(
      "Cadence can't build a model with Payload catalog rev 2 in this combination. Change its place, or remove it.",
    );
  });
});

describe("field errors (#545): each of the eight codes in its own words", () => {
  const draftNames = (i: number) => ["Bus catalog rev 4", "Payload catalog rev 2"][i] ?? null;
  const fe = (code: string, details: Record<string, unknown> = {}) => {
    const r = decode(invalidOpFieldErrors, {
      errors: [{ path: "document", message: "srv", code, details }],
    });
    if (!r.ok) throw new Error(r.error.message);
    const first: CompositionFieldError | undefined = r.value[0];
    if (!first) throw new Error("no error");
    return fieldErrorWords(first, draftNames);
  };
  it("words every documented code distinctly", () => {
    const words = compositionFieldCodes.map((c) =>
      fe(c, { index: 1, max: c === "mount_too_deep" ? 4 : 8, composition_id: "cmp", number: 3 }),
    );
    expect(new Set(words).size).toBe(compositionFieldCodes.length);
    expect(words.some((w) => w === "srv")).toBe(false);
  });
  it("names the catalog by its index, and links an existing composition by number", () => {
    expect(fe("primary_mount_taken", { index: 1 })).toBe(
      "Payload catalog rev 2 is at the top too. Only one catalog sits at the top: give this one a place.",
    );
    expect(fe("composition_exists", { composition_id: "cmp", number: 3 })).toBe(
      "That's composition 3: the same catalogs at the same places.",
    );
    expect(fe("mount_too_deep", { index: 0, max: 4 })).toBe(
      "Bus catalog rev 4's place is more than 4 levels deep.",
    );
  });
  it("keeps the server's sentence for a code it doesn't know", () => {
    expect(fe("composition_new_rule")).toBe("srv");
  });
});

describe("read and compose refusals", () => {
  const err = (kind: "forbidden" | "not_found" | "invalid", code: string): ApiError =>
    kind === "invalid" ? { kind, code, message: "", details: null } : { kind, code, message: "" };
  it("words the documented answers", () => {
    expect(readFailureWords(err("forbidden", "forbidden"))).toMatch(/stage configuration changes/);
    expect(readFailureWords(err("invalid", "invalid_cursor"))).toMatch(/starts again/);
    expect(readFailureWords(err("not_found", "composition_not_found"))).toBe(
      "That composition isn't in this mission.",
    );
    expect(readFailureWords(err("not_found", "layer_not_found"))).toBe(
      "That catalog isn't imported in this mission any more.",
    );
    expect(readFailureWords(err("not_found", "other"))).toBeNull();
    expect(COMPOSE_FORBIDDEN).toMatch(/mission managers/);
  });
});
