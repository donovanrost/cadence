import { describe, expect, it } from "vite-plus/test";
import { setRoomSentence } from "../../changes/bounds.ts";

/** QA-12701 (R130): the console says a batch will not fit before the operator stages it. */
describe("a batch that does not fit the open change set", () => {
  it("is refused in words, with the real numbers, before staging", () => {
    expect(setRoomSentence({ op_count: 880, op_limit: 1_000 }, 300)).toBe(
      "Change set full: 880 of 1,000 changes are staged and this adds 300. Submit and apply this set, then stage the rest.",
    );
  });
  it("is accepted when it fits exactly, or when there is no open set", () => {
    expect(setRoomSentence({ op_count: 500, op_limit: 1_000 }, 500)).toBeNull();
    expect(setRoomSentence(null, 500)).toBeNull();
  });
  it("two batches of 500 fit; a third change does not", () => {
    expect(setRoomSentence({ op_count: 500, op_limit: 1_000 }, 500)).toBeNull();
    expect(setRoomSentence({ op_count: 1_000, op_limit: 1_000 }, 1)).toContain("1,000 of 1,000");
  });
});
