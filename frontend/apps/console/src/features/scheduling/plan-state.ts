import type { ApiError, RemoteState } from "@/api";
import type { DayDemand, Draft, PlanDetail, PlanSummary, RunPhase } from "./api/index.ts";

/**
 * K1 view state (plans/scheduling.md "K1 state model", ux ScheduleFlow "K1 plan states").
 * Derived from the reads; screens switch on `kind` exhaustively.
 */
export type PlanView =
  | { kind: "loading" }
  | { kind: "failed"; error: ApiError }
  | { kind: "not_set_up"; missing: readonly string[] }
  | { kind: "no_draft"; last: PlanSummary | null; demand: DayDemand | null }
  | { kind: "drafting"; phase: RunPhase | null; startedAt: string | null }
  /** `stoppedAt`: last recorded progress, so "stopped at or after" (api 413c8e18). */
  | { kind: "interrupted"; phase: RunPhase | null; stoppedAt?: string | null | undefined }
  | { kind: "draft_failed"; message: string }
  | { kind: "plan"; plan: PlanDetail; fromRun: boolean };

/** U28: the day's open (not yet applied) repair proposal, newest first, for the K1 callout. */
export function openProposal(proposals: readonly PlanSummary[]): PlanSummary | null {
  return (
    proposals.find(
      (p) => p.repair_of !== null && (p.state === "draft" || p.state === "pending_approval"),
    ) ?? null
  );
}

export function planView(
  input: Readonly<{
    notSetUp: readonly string[] | null;
    runId: string | null;
    draft: RemoteState<Draft> | null;
    plans: RemoteState<{ plans: readonly PlanSummary[] }>;
    /** The plan the day opens (null value: none), read beside `plans` (QA-5403); null: not read. */
    plan: RemoteState<PlanDetail | null> | null;
    demand?: DayDemand | null;
  }>,
): PlanView {
  if (input.notSetUp) return { kind: "not_set_up", missing: input.notSetUp };
  if (input.runId && input.draft) {
    const d = input.draft;
    if (d.status === "loading") return { kind: "loading" };
    if (d.status === "failed") return { kind: "failed", error: d.error };
    const { run, plan } = d.value;
    switch (run.state) {
      case "queued":
      case "running":
        return { kind: "drafting", phase: run.phase, startedAt: run.started_at };
      case "interrupted":
        return { kind: "interrupted", phase: run.phase, stoppedAt: run.stopped_at };
      case "failed":
      case "canceled":
        return {
          kind: "draft_failed",
          message:
            run.failure?.message ??
            (run.state === "canceled" ? "The draft was canceled." : "Drafting failed."),
        };
      case "completed":
      case "partial":
        return plan
          ? { kind: "plan", plan, fromRun: true }
          : { kind: "draft_failed", message: "The draft finished without a plan." };
    }
  }
  const p = input.plan;
  if (!p || p.status === "loading" || input.plans.status === "loading") return { kind: "loading" };
  if (p.status === "failed") return { kind: "failed", error: p.error };
  if (input.plans.status === "failed") return { kind: "failed", error: input.plans.error };
  if (!p.value)
    return {
      kind: "no_draft",
      last: input.plans.value.plans[0] ?? null,
      demand: input.demand ?? null,
    };
  return { kind: "plan", plan: p.value, fromRun: false };
}
