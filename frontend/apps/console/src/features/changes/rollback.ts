import type { ApiError } from "@/api";
import { errorCode, failureOutcome } from "./actions.ts";
import { rollbackTooLargeSentence } from "./bounds.ts";

/** The rollback refusals in words (U20 for the rest). */
export function rollbackErrorText(error: ApiError, to: number): string {
  switch (errorCode(error)) {
    case "invalid_rollback_target":
      return `r${to} can't be a rollback target. Pick a revision from r1 up to the one before the live revision.`;
    case "change_set_open":
      return "Apply or discard the staged changes first.";
    case "rollback_too_large":
      return rollbackTooLargeSentence(error, to);
    case "nothing_to_roll_back":
      return `Nothing differs between r${to} and the live revision.`;
    case null:
    default:
      return error.kind === "forbidden"
        ? "You can't roll back configuration here."
        : failureOutcome(error, "staged").sentence;
  }
}
