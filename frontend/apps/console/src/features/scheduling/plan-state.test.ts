import { describe, expect, it } from "vite-plus/test";
// Static, not `await import` in a test body: the module's transform and load counted against the
// 5 s test timeout and timed out under load (devops' flake tracker, 11-17).
import { planDetailReader, plansReader, type Draft, type PlanSummary } from "./api/index.ts";
import { planView } from "./plan-state.ts";

const NO_GAPS = { spacecraft_uncovered: 0, contacts_short: 0, gaps: 0 };

const ready = <T>(value: T) => ({ status: "ready" as const, value, receivedAt: new Date(0) });
const run = (state: Draft["run"]["state"]): Draft => ({
  run: {
    id: "run_1",
    state,
    phase: "searching",
    horizon: { from: "2026-11-10T00:00:00Z", to: "2026-11-11T00:00:00Z" },
    failure: null,
    started_at: "2026-11-09T10:00:00Z",
    updated_at: "2026-11-09T10:01:00Z",
    stopped_at: "2026-11-09T10:01:00Z",
  },
  plan: null,
});
const noPlans = ready({ plans: [] as PlanSummary[] });

describe("planView", () => {
  it("prefers not-set-up, then the followed run", () => {
    expect(
      planView({
        notSetUp: ["fleet_planning_policy"],
        runId: null,
        draft: null,
        plans: noPlans,
        plan: null,
      }).kind,
    ).toBe("not_set_up");
    expect(
      planView({
        notSetUp: null,
        runId: "run_1",
        draft: ready(run("running")),
        plans: noPlans,
        plan: null,
      }),
    ).toMatchObject({ kind: "drafting", phase: "searching" });
    expect(
      planView({
        notSetUp: null,
        runId: "run_1",
        draft: ready(run("interrupted")),
        plans: noPlans,
        plan: null,
      }).kind,
    ).toBe("interrupted");
  });

  it("never reports a finished run without a plan as a plan", () => {
    expect(
      planView({
        notSetUp: null,
        runId: "run_1",
        draft: ready(run("completed")),
        plans: noPlans,
        plan: null,
      }).kind,
    ).toBe("draft_failed");
  });

  it("offers a draft when the day has no current plan", () => {
    expect(
      planView({ notSetUp: null, runId: null, draft: null, plans: noPlans, plan: ready(null) })
        .kind,
    ).toBe("no_draft");
    expect(
      planView({ notSetUp: null, runId: null, draft: null, plans: noPlans, plan: null }).kind,
    ).toBe("loading");
  });
});

describe("openProposal", () => {
  it("U28: an unapplied repair is the open proposal; a booked one is not", async () => {
    const { openProposal } = await import("./plan-state.ts");
    const repairOf = { plan: { id: "booked", version: 1 }, run_id: "run_9" };
    const proposal: PlanSummary = {
      id: "repair",
      version: 1,
      state: "draft",
      window: { from: null, to: null },
      author: null,
      counts: { passes: 40, minutes: 320, conflicts: 0, unsatisfied: 0 },
      ready_to_approve: false,
      updated_at: "2026-11-10T10:00:00Z",
      created_at: null,
      superseded: null,
      repair_of: repairOf,
    };
    expect(openProposal([proposal])?.id).toBe("repair");
    expect(openProposal([{ ...proposal, state: "reserved" }])).toBeNull();
  });
});

describe("plan state decoding (#52)", () => {
  it("reads unconfirmed, and an unknown state as unrecognized instead of failing", () => {
    const row = (state: string) => ({
      id: "p",
      version: 1,
      state,
      window: { from: null, to: null },
      author: null,
      counts: { passes: 1, minutes: 8, conflicts: 0, unsatisfied: 0 },
      ready_to_approve: false,
      updated_at: "2026-11-10T10:00:00Z",
    });
    const read = plansReader({ plans: [row("unconfirmed"), row("something_new")] });
    expect(read.plans.map((p) => p.state)).toEqual(["unconfirmed", "unrecognized"]);
  });

  it("reads #485's authors: a nameless member, a non-member, and Cadence without an id", () => {
    const row = (author: unknown) => ({
      id: "p",
      version: 1,
      state: "draft",
      window: { from: null, to: null },
      author,
      counts: { passes: 1, minutes: 8, conflicts: 0, unsatisfied: 0 },
      ready_to_approve: false,
      updated_at: "2026-11-10T10:00:00Z",
    });
    const read = plansReader({
      plans: [
        row({ kind: "user", id: "u1", name: null }),
        row({ kind: "user", id: null, name: null }),
        row({ kind: "system", name: "Cadence" }),
      ],
    });
    expect(read.plans.map((p) => p.author)).toEqual([
      { kind: "user", id: "u1", name: null },
      { kind: "user", id: null, name: null },
      { kind: "system", id: null, name: "Cadence" },
    ]);
  });
});

describe("plan detail chain_head (qa #30)", () => {
  it("reads the server's bare id, an {id, version} object, or nothing", () => {
    const detail = (chain_head: unknown) => ({
      id: "p",
      version: 1,
      state: "reserved",
      window: { from: null, to: null },
      author: null,
      counts: { passes: 0, minutes: 0, conflicts: 0, unsatisfied: 0 },
      ready_to_approve: false,
      updated_at: "2026-11-10T10:00:00Z",
      passes: [],
      passes_page: { total: 0, offset: 0, limit: 500 },
      demand: { rule_met: 0, rule_total: 0, coverage: NO_GAPS, spacecraft: [], rules: [] },
      unmet: [],
      conflicts: [],
      chain: [{ id: "root", version: 1 }],
      ...(chain_head === undefined ? {} : { chain_head }),
    });
    expect(planDetailReader(detail("contact_plan_head")).chain_head).toBe("contact_plan_head");
    expect(planDetailReader(detail({ id: "head", version: 2 })).chain_head).toBe("head");
    expect(planDetailReader(detail(undefined)).chain_head).toBeNull();
    expect(planDetailReader(detail(null)).chain_head).toBeNull();
  });
});

describe("interrupted draft stop time (api 413c8e18)", () => {
  it("carries the run's stopped_at into the view", async () => {
    const { planView } = await import("./plan-state.ts");
    expect(
      planView({
        notSetUp: null,
        runId: "run_1",
        draft: ready(run("interrupted")),
        plans: noPlans,
        plan: null,
      }),
    ).toEqual({ kind: "interrupted", phase: "searching", stoppedAt: "2026-11-09T10:01:00Z" });
  });
});
