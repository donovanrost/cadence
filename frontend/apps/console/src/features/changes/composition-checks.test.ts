import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api";
import { previewReader } from "./actions.ts";
import { compatibilityGoSentence } from "./checks-view.ts";
import { checkTitle, whyPlaceholder } from "./holds.ts";
import { groupedLines } from "./itemLines.ts";

/** A preview in the change-set API's shape with the given diff kinds and compatibility items. */
function preview(kinds: readonly string[], items: readonly object[], verdict = "go") {
  const r = decode(previewReader, {
    verdict,
    diffs: kinds.map((kind, i) => ({ kind, entity_id: `e${i}`, action: "create" })),
    checks: [{ key: "compatibility", verdict, items }],
    effects: [],
  });
  if (!r.ok) throw new Error(JSON.stringify(r.error));
  return r.value;
}
const item = (reason: string) => ({
  kind: "mission_model_composition",
  reason,
  details: { layer: "layer-pl", mount: "/payload" },
});

describe("Changes reads a composition's checks (D4, #545)", () => {
  it("says what the compatibility check covered when it's GO", () => {
    expect(compatibilityGoSentence(preview(["mission_model_composition"], []))).toBe(
      "The new combination of catalogs builds, with no overlaps",
    );
    expect(compatibilityGoSentence(preview(["transport"], []))).toBe(
      "Profile framing matches every transport's ingress",
    );
    expect(compatibilityGoSentence(preview(["transport", "mission_model_composition"], []))).toBe(
      "Profile framing matches every transport's ingress, and the new combination of catalogs builds, with no overlaps",
    );
  });

  it("titles and words the two NO-GOs and the re-key HOLD", () => {
    const noGo = preview(["mission_model_composition"], [item("mm_mount_collision")], "no_go");
    expect(noGo.checks[0]?.verdict).toBe("no_go");
    expect(checkTitle(noGo.checks[0]?.items ?? [])).toBe("Catalogs overlap");
    expect(groupedLines(noGo.checks[0]?.items ?? [])).toEqual([
      "Two catalogs in this composition overlap. Give one a place that doesn't contain the other.",
    ]);
    const compile = preview(["mission_model_composition"], [item("mm_compile_no_go")], "no_go");
    expect(checkTitle(compile.checks[0]?.items ?? [])).toBe("Combination can't be built");
    const rekey = preview(["mission_model_composition"], [item("mm_rekey")], "hold");
    expect(checkTitle(rekey.checks[0]?.items ?? [])).toBe("Names change");
    expect(whyPlaceholder(rekey)).toBe("Why these names can change");
  });

  it("doesn't offer a NO-GO check's items for acknowledgement", () => {
    expect(
      whyPlaceholder(
        preview(
          ["mission_model_composition"],
          [item("mm_mount_collision"), item("mm_rekey")],
          "no_go",
        ),
      ),
    ).toBeNull();
  });
});
