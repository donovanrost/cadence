import { formatWeekdayDayMonth } from "@/ui";
import { actor, decoders, type Decoded } from "@/api";
import { planStates } from "@/features/scheduling/index.ts";
import { decidedReader } from "./decided.ts";

/** Contract: docs/apogee/api/scheduling.md, "Dry run before saving" (writes nothing). */
const { array, integer, nullable, object, string, token } = decoders;

const draftsShape = {
  drafts: array(
    object({
      plan: object({ id: token, version: integer }),
      // api drift sweep 11-13: null for a draft with no passes yet (contact_plan_overview.ex:76).
      day: nullable(string),
      author: nullable(actor),
      state: decoders.known(planStates),
    }),
    500,
  ),
};
export const reader = object(draftsShape);
/** A template's read also carries the days an edit leaves alone (U48), counted by the server (#793). */
export const templateReader = object({ ...draftsShape, decided_counts: decidedReader });
export type SupersededDraft = Decoded<typeof reader>["drafts"][number];

/** "2026-11-15" → "Sun 15 Nov" (sentence case inside prose). */
function dayText(day: string): string {
  return formatWeekdayDayMonth(day);
}

/**
 * ux ContactPlanning.md: "Saving v3 supersedes 2 open drafts: Wed 11 Nov (R1, Mira K.), Thu 12 Nov
 * (R1, you). They'll need drafting again."
 */
export function supersedeSentence(
  drafts: readonly SupersededDraft[],
  nextVersion: number,
  userId: string,
  /** What supersedes them: "Saving v3" by default; "Closing it" / "Canceling it" for requirements. */
  doing = `Saving v${nextVersion}`,
): string {
  const n = drafts.length;
  const list = drafts
    .map((d) => {
      const who = d.author ? (d.author.id === userId ? "you" : d.author.name) : null;
      return `${d.day ? dayText(d.day) : "No passes yet"} (r${d.plan.version}${who ? `, ${who}` : ""})`;
    })
    .join(", ");
  return `${doing} supersedes ${n === 1 ? "1 open draft" : `${n} open drafts`}: ${list}. ${n === 1 ? "It'll" : "They'll"} need drafting again.`;
}
