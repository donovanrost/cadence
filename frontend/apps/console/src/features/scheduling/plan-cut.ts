import { decoders as d } from "@/api";
import { formatCount } from "@/ui";
import type { PlanDetail } from "./api/index.ts";

const total = (list: readonly unknown[]) => d.cutTotal(list);
const part = (list: readonly unknown[], noun: string): string | null =>
  d.omittedOf(list) > 0 ? `${formatCount(total(list))} ${noun}` : null;
/** How many items past their cut a set of nested lists holds, summed. */
const nested = <T>(items: readonly T[], pick: (item: T) => readonly unknown[]) =>
  items.reduce((n, item) => n + d.omittedOf(pick(item)), 0);

/**
 * QA-2416 (R133): the plan detail's lists are cut (`d.cut`) with no server bound on them: the
 * demand rules, the unmet requirements' reasons, the conflicts and at-risk entries (and the pass
 * ids inside each), the repair chain, the approval's accepted gaps and the providers named. The
 * server holds more than the console lists when this returns a sentence; it names what, so the
 * counts and the words drawn from these lists are not read as the whole.
 */
export function planCutText(plan: PlanDetail): string | null {
  const parts = [
    part(plan.demand.rules, "contact rules"),
    part(plan.unmet, "unmet requirements"),
    part(plan.conflicts, "conflicts"),
    part(plan.at_risk, "at-risk entries"),
    part(plan.chain ?? [], "plans in the repair chain"),
    part(plan.approval?.exceptions ?? [], "accepted gaps"),
    part(plan.previous_round?.acknowledgements ?? [], "gap reasons of the round before"),
    part(plan.execution?.provider_names ?? [], "providers"),
    part(plan.provider_freeze?.by_provider ?? [], "offer expiries"),
  ].filter((p): p is string => p !== null);
  const reasons = nested(plan.unmet, (u) => u.why);
  if (reasons > 0) parts.push(`${formatCount(reasons)} reasons past the first of each requirement`);
  const ids =
    nested(plan.conflicts, (c) => c.snapshot_ids) + nested(plan.at_risk, (c) => c.snapshot_ids);
  if (ids > 0) parts.push(`${formatCount(ids)} passes in conflicts and at-risk entries`);
  return parts.length === 0
    ? null
    : `The plan holds more than is listed here: ${parts.join(", ")} in all.`;
}

/** Conflicts on the plan, the ones the console lists and the ones it left out. */
export const conflictCount = (plan: Pick<PlanDetail, "conflicts">): number => total(plan.conflicts);

/**
 * Passes inside a degraded window: the pass ids of the entries listed, with the ids cut from
 * them, and at least one for each entry cut (QA-2416).
 */
export const atRiskCount = (plan: Pick<PlanDetail, "at_risk">): number =>
  plan.at_risk.reduce((n, r) => n + total(r.snapshot_ids), 0) + d.omittedOf(plan.at_risk);
