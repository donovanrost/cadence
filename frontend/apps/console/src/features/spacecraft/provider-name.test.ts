import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api";
import { previewReader } from "@/features/changes/index.ts";
import { configWith } from "./config.fixtures.ts";
import { configStateReader } from "@/features/changes/shapes.ts";
import { providerNameError, readProviderName, stagedProviderName } from "./provider-name.ts";

const ENDPOINT = "spacecraft_runtime:sc-312";
const op = (entity: string, value: unknown) => ({
  kind: "source_endpoint",
  entity_id: entity,
  action: "update",
  paths: ["source_ref"],
  payload: { changes: [{ path: "source_ref", value }] },
});
function changeSet(ops: readonly Record<string, unknown>[]) {
  const r = decode(configStateReader, configWith(ops));
  if (!r.ok) throw new Error(r.error.message);
  return r.value.change_set;
}
function preview(errors: readonly Record<string, unknown>[]) {
  const r = decode(previewReader, {
    verdict: "no_go",
    checks: [
      {
        key: "validation",
        verdict: "no_go",
        items: [{ kind: "source_endpoint", entity_id: ENDPOINT, errors }],
      },
    ],
    effects: [],
  });
  if (!r.ok) throw new Error(r.error.message);
  return r.value;
}

describe("provider name words and reads (#1201)", () => {
  it("reads the staged name for this endpoint only, the last one winning, with who and when", () => {
    const set = changeSet([
      op("spacecraft_runtime:sc-9", "OTHER"),
      op(ENDPOINT, "A"),
      op(ENDPOINT, "B"),
    ]);
    expect(stagedProviderName(set, ENDPOINT)).toEqual({
      value: "B",
      line: "Staged by Mira K. at 11-16 21:00Z",
    });
    expect(stagedProviderName(changeSet([]), ENDPOINT)).toBeNull();
    expect(stagedProviderName(null, ENDPOINT)).toBeNull();
  });

  it("words source_ref_used_by_spacecraft with the other craft's name (#1214)", () => {
    expect(
      providerNameError(
        preview([
          {
            path: "source_ref",
            message: "LUTHIEN-7 already uses this provider name.",
            code: "source_ref_used_by_spacecraft",
            details: { spacecraft_name: "LUTHIEN-7" },
          },
        ]),
        "EARENDIL-312",
      ),
    ).toBe("LUTHIEN-7 already uses this provider name. Use another name.");
    expect(
      providerNameError(
        preview([{ path: "source_ref", message: "Used.", code: "source_ref_used_by_spacecraft" }]),
        "EARENDIL-312",
      ),
    ).toBe("Another spacecraft already uses this provider name. Use another name.");
  });

  it("words source_ref_taken; another error on the field reads as the server's", () => {
    expect(
      providerNameError(
        preview([{ path: "source_ref", message: "Taken.", code: "source_ref_taken" }]),
        "EARENDIL-312",
      ),
    ).toBe(
      "Another source endpoint of EARENDIL-312 already uses this provider name. Use another name.",
    );
    expect(
      providerNameError(
        preview([{ path: "source_ref", message: "Enter the provider's name.", code: "new_code" }]),
        "EARENDIL-312",
      ),
    ).toBe("Enter the provider's name.");
    expect(
      providerNameError(preview([{ path: "relay", message: "Bad relay." }]), "EARENDIL-312"),
    ).toBeNull();
  });

  it("trims the typed name and keeps it to 1–200 characters", () => {
    expect(readProviderName("  E312 ")).toEqual({ ok: true, value: "E312" });
    expect(readProviderName("  ").ok).toBe(false);
    expect(readProviderName("x".repeat(201))).toEqual({
      ok: false,
      error: "Use 200 characters or fewer.",
    });
  });
});
