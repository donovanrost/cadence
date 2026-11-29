import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, missionId } from "@/api/index.ts";
import { compositionRow, fetchLayersPage, fetchRekeyPage } from "./api.ts";
import { appliedCompositions } from "./findings.ts";
import { approvalView, compositionChoiceLabel, identityKindWord } from "./words.ts";

afterEach(() => vi.unstubAllGlobals());

/** A composition row in setup.md's shape (#1276). */
const row = {
  composition_id: "mission_model_composition:abc",
  number: 4,
  created_at: "2026-12-01T09:12:00Z",
  created_by: { kind: "user", id: "u-1", name: "Owen P." },
  imported_layers: [
    {
      layer_id: "layer-bus",
      mount: "/",
      content_sha256: "a".repeat(64),
      catalog_revision: { id: "r4", number: 4, database: { name: "Bus" } },
    },
    {
      layer_id: "layer-pl",
      mount: "/payload",
      content_sha256: "b".repeat(64),
      catalog_revision: { id: "r2", number: 2, database: { name: "Payload" } },
    },
  ],
  effective_revision_id: "mmr-9",
  approval: "pending",
};

function stub(body: unknown) {
  const urls: string[] = [];
  vi.stubGlobal(
    "fetch",
    vi.fn((url: string) => {
      urls.push(url);
      return Promise.resolve(new Response(JSON.stringify(body), { status: 200 }));
    }),
  );
  return urls;
}

describe("D4 reads (setup.md › Mission compositions)", () => {
  it("decodes a composition row and words its approval and choice label", () => {
    const r = decode(compositionRow, row);
    if (!r.ok) throw new Error(r.error.message);
    expect(compositionChoiceLabel(r.value)).toBe("Composition 4 · 2 catalogs");
    expect(approvalView(r.value.approval)).toEqual({
      state: "caution",
      word: "Waiting for approval",
    });
    expect(approvalView({ unrecognized: "suspended" }).word).toBe("Suspended");
  });

  it("pages the catalogs with a search and a cursor, reading the total", async () => {
    const urls = stub({
      data: {
        layers: [
          {
            layer_id: "layer-bus",
            name: "Bus",
            catalog_revision: { id: "r4", number: 4, database: { name: "Bus" } },
            suggested_mount: null,
            content_sha256: "a".repeat(64),
          },
        ],
      },
      meta: { total: 12, next_cursor: "c2" },
    });
    const r = await fetchLayersPage(
      { missionId: missionId("m-1"), q: " bus " },
      "c1",
      new AbortController().signal,
    );
    expect(urls[0]).toBe("/api/v1/missions/m-1/catalog/layers?q=bus&cursor=c1");
    if (!r.ok) throw new Error(JSON.stringify(r.error));
    expect(r.value.next).toBe("c2");
    expect(r.value.meta.total).toBe(12);
  });

  it("asks the re-key read with the layer and both absolute mounts", async () => {
    const urls = stub({
      data: {
        identities: [{ kind: "monitoring_policy", from_name: "EPS.lim", to_name: "bus.EPS.lim" }],
      },
      meta: { total: 1, next_cursor: null },
    });
    const r = await fetchRekeyPage(
      { missionId: missionId("m-1"), layerId: "layer-bus", from: "/", to: "/bus" },
      null,
      new AbortController().signal,
    );
    expect(urls[0]).toBe("/api/v1/missions/m-1/catalog/rekey?layer=layer-bus&from=%2F&to=%2Fbus");
    if (!r.ok) throw new Error(JSON.stringify(r.error));
    expect(r.value.items.map((i) => identityKindWord(i.kind))).toEqual(["Monitoring rule"]);
  });

  it("reads an applied answer's compositions, absent on any other answer", () => {
    const r = decode(appliedCompositions, [
      { composition_id: "c", number: 4, effective_revision_id: "mmr-9" },
    ]);
    expect(r.ok && r.value?.[0]?.number).toBe(4);
    expect(decode(appliedCompositions, undefined)).toEqual({ ok: true, value: undefined });
  });
});
