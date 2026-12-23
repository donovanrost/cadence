import { describe, expect, it } from "vite-plus/test";
import type { ApiError } from "@/api";
import { failureOutcome } from "./actions.ts";
import { rollbackErrorText } from "./rollback.ts";

/** QA-12701 (R130): the refusals of a full change set and of a rollback past its bound, with the real numbers. */
const refused = (code: "change_set_full" | "rollback_too_large", details: unknown): ApiError => ({
  kind: "conflict",
  code,
  message: "x",
  details,
});

describe("a full change set is worded with its numbers", () => {
  const error = refused("change_set_full", { limit: 1000, staged: 880, adding: 300 });
  it("says how many changes are staged, how many this adds, and the way out", () => {
    const outcome = failureOutcome(error, "staged");
    expect(outcome.changed).toBe(false);
    expect(outcome.sentence).toBe(
      "Nothing was staged. Change set full: 880 of 1,000 changes are staged and this adds 300. Submit and apply this set, then stage the rest.",
    );
  });
  it("never prints undefined or NaN when the details are missing", () => {
    const outcome = failureOutcome(refused("change_set_full", null), "staged");
    expect(outcome.sentence).toBe(
      "Nothing was staged. Change set full: it holds the most changes one set can. Submit and apply this set, then stage the rest.",
    );
  });
});

describe("a rollback past its bound is worded with its numbers", () => {
  it("names the revision, the changes it would undo and the most one rollback can", () => {
    const error = refused("rollback_too_large", { entries: 2340, limit: 1000 });
    expect(rollbackErrorText(error, 5)).toBe(
      "Rolling back to r5 would undo 2,340 changes; a rollback can undo at most 1,000. Roll back to a more recent revision first.",
    );
  });
});
