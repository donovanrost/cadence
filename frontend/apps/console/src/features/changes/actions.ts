import type { RouteLocationRaw } from "vue-router";
import { changeSetFullSentence } from "./bounds.ts";
import { codeOf, isError, decoders, outcomeUnknown, type ApiError, detailsOf } from "@/api";
const { array, integer, object, string } = decoders;
export type { SubmitResult } from "./submitResult.ts";
export {
  diffEntry,
  diffField,
  previewReader,
  type DiffEntry,
  type Preview,
  type PreviewItem,
} from "./preview.ts";

/** The server's error tag (docs/apogee/api/changes.md § Errors), when the error carries one. */
export function errorCode(error: ApiError): string | null {
  return codeOf(error);
}

/** People-facing sentence for a change-set rejection, keyed by the facade tag. */
export function rejectionSentence(error: ApiError): string {
  switch (errorCode(error)) {
    case "change_set_changed":
      return "Someone changed the staged set while you were looking. It has been reloaded; check it and try again.";
    case "frozen_in_review":
      return "The change set is in review, so staging is paused.";
    case "reviewer_is_author":
      return "You staged part of this set, so you can't approve it. Another person must review it.";
    case "activation_policy_changed":
      return "The approval policy changed since this was submitted. The set has reopened.";
    case "checks_failed":
      return "Checks failed: nothing changed. Fix the NO-GO items and try again.";
    case "holds_not_acknowledged":
      return "Read and acknowledge the holds before applying.";
    case "holds_blocking":
      return "A blocking hold remains, so nothing was applied. It can't be acknowledged; apply once it clears (see the checks).";
    case "catalog_command_in_flight":
      return "Commands started on the affected spacecraft, so nothing was applied. Try again when they finish.";
    case "reason_required":
      return "Say why (10 characters or more).";
    case "comment_required":
      return "Add a comment for the author.";
    case "nothing_staged":
      return "Nothing is staged.";
    case null:
    default:
      return "message" in error ? error.message : "Request failed.";
  }
}

/** `invalid_op` details: which op (by index) failed, and why. */
export function invalidOpDetails(error: ApiError): Readonly<{
  index: number;
  errors: readonly Readonly<{ path: string; message: string }>[];
}> | null {
  if (errorCode(error) !== "invalid_op" || !("details" in error)) return null;
  const parsed = decoders.decode(
    // bound: invalid_op details are read with decode(): a miss reads as no details and never fails a read
    object({ index: integer, errors: array(object({ path: string, message: string }), 200) }),
    error.details,
  );
  return parsed.ok ? parsed.value : null;
}

export type FailureOutcome = Readonly<{
  /** false: the server rejected it, nothing changed. null: we can't tell (reply lost or unreadable). */
  changed: false | null;
  sentence: string;
  /** U65: where to go about it ('Open the report' on a failed model comparison). */
  link?: Readonly<{ label: string; to: RouteLocationRaw }>;
}>;

const comparisonFailed = decoders.object({ mission_model_revision_id: decoders.token });

/**
 * Every stage/apply failure says whether anything changed (ux review 2026-11-09). A rejection
 * means nothing changed; an unreadable reply or a lost connection means we can't tell.
 */
export function failureOutcome(
  error: ApiError,
  verb: "staged" | "applied" | "changed",
): FailureOutcome {
  if (error.kind === "malformed")
    return {
      changed: null,
      sentence: `The server's reply wasn't understood, so it isn't clear whether anything was ${verb}. Check Staged changes before trying again.`,
    };
  if (error.kind === "unavailable" && error.status === 0)
    return {
      changed: null,
      sentence: `The connection dropped, so it isn't clear whether anything was ${verb}. Check Staged changes before trying again.`,
    };
  // qa #19: a 500 can arrive after the write committed; it's unclear, never "nothing changed".
  if (error.kind === "unavailable" && outcomeUnknown(error))
    return {
      changed: null,
      sentence: `The server failed while answering, so it isn't clear whether anything was ${verb}. Check Staged changes and Revisions now, before trying again.`,
    };
  // QA-12701: the set is full, the server's numbers, in words (a rollback past its bound is worded by rollbackErrorText).
  if (isError(error, "change_set_full"))
    return { changed: false, sentence: `Nothing was ${verb}. ${changeSetFullSentence(error)}` };
  // Field-level rejections (e.g. DECISIONS #36 catalog refusal) name the field and the route.
  const fields = invalidOpDetails(error);
  if (fields && fields.errors.length > 0)
    return {
      changed: false,
      sentence: `Nothing was ${verb}. ${fields.errors.map((e) => (e.path ? `${e.path}: ${e.message}` : e.message)).join(" · ")}`,
    };
  // invalid_params: details keyed by field (`{comment: "is required"}` or a list of messages).
  if (errorCode(error) === "invalid_params" && "details" in error) {
    const d = error.details;
    if (d !== null && typeof d === "object" && !Array.isArray(d)) {
      const parts = Object.entries(d).flatMap(([field, v]) =>
        typeof v === "string"
          ? [`${field}: ${v}`]
          : Array.isArray(v)
            ? v.filter((m): m is string => typeof m === "string").map((m) => `${field}: ${m}`)
            : [],
      );
      if (parts.length > 0)
        return { changed: false, sentence: `Nothing was ${verb}. ${parts.join(" · ")}` };
    }
  }
  // U63/U65: the server's sentence already says "Not applied: …" and names what (ux).
  if (
    (isError(error, "telemetry_app_not_installed") ||
      isError(error, "telemetry_packet_inputs_required") ||
      isError(error, "mission_model_revision_not_approved") ||
      isError(error, "mission_model_comparison_failed")) &&
    "message" in error &&
    error.message
  ) {
    const report = isError(error, "mission_model_comparison_failed")
      ? detailsOf(error, comparisonFailed)
      : null;
    return {
      changed: false,
      sentence: error.message,
      ...(report
        ? {
            link: {
              label: "Open the report",
              to: {
                name: "setup.catalog.model",
                params: { revisionId: report.mission_model_revision_id },
              },
            },
          }
        : {}),
    };
  }
  return { changed: false, sentence: `Nothing was ${verb}. ${rejectionSentence(error)}` };
}
