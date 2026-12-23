import { describe, expect, it } from "vite-plus/test";
import { decode, type ApiError } from "@/api/index.ts";
import { sendRefusal } from "./send-words.ts";
import { snapshotWire } from "./fixtures.ts";
import { snapshotReader } from "./api.ts";

/** QA-13301: a refusal naming more than 100 unapproved revisions says how many it left out. */
describe("unapproved revisions past the cut", () => {
  it("says 'and N more'", () => {
    const ids = Array.from({ length: 103 }, (_, i) => `mm-${i}`);
    const numbers = Array.from({ length: 103 }, (_, i) => i + 1);
    const e: ApiError = {
      kind: "conflict",
      code: "mission_model_revision_not_approved",
      message: "x",
      details: { mission_model_revision_ids: ids, catalog_revision_numbers: numbers },
    };
    const r = decode(snapshotReader, snapshotWire());
    if (!r.ok) throw r.error;
    expect(sendRefusal(e, r.value).text).toContain(" and 3 more aren't approved yet.");
  });
});
