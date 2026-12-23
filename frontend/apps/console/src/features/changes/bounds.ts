import { decoders, detailsOf, type ApiError } from "@/api";
import { formatCount } from "@/ui";

const { integer, object } = decoders;

/**
 * The server's bounds on a change set and a rollback (QA-12701, R130;
 * `Cadence.Fleet.ChangeSets.Limits`). The refusals carry the numbers; the words use them, and fall
 * back to a sentence without numbers when a reply lacks them.
 */
const full = object({ limit: integer, staged: integer, adding: integer });
const tooLarge = object({ entries: integer, limit: integer });

const WAY_OUT = "Submit and apply this set, then stage the rest.";

/** "Change set full: 880 of 1,000 changes are staged and this adds 300." plus the way out. */
export function changeSetFullSentence(error: ApiError): string {
  const d = detailsOf(error, full);
  return d
    ? fullText(d.staged, d.limit, d.adding)
    : `Change set full: it holds the most changes one set can. ${WAY_OUT}`;
}

/**
 * Before staging: the open set's ops and the most it holds (`op_count`, `op_limit`), and how many
 * ops this stage adds. The sentence the server's refusal would give, or null when it fits.
 */
export function setRoomSentence(
  set: Readonly<{ op_count: number; op_limit: number }> | null,
  adding: number,
): string | null {
  if (!set || set.op_count + adding <= set.op_limit) return null;
  return fullText(set.op_count, set.op_limit, adding);
}

const fullText = (staged: number, limit: number, adding: number): string =>
  `Change set full: ${formatCount(staged)} of ${formatCount(limit)} changes are staged and this adds ${formatCount(adding)}. ${WAY_OUT}`;

/** "Rolling back to r5 would undo 2,340 changes; a rollback can undo at most 1,000. …" */
export function rollbackTooLargeSentence(error: ApiError, to: number): string {
  const d = detailsOf(error, tooLarge);
  return d
    ? `Rolling back to r${to} would undo ${formatCount(d.entries)} changes; a rollback can undo at most ${formatCount(d.limit)}. Roll back to a more recent revision first.`
    : `Rolling back to r${to} would undo more changes than one rollback can. Roll back to a more recent revision first.`;
}
