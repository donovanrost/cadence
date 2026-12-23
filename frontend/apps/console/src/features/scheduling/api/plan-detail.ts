import {
  actor,
  decoders as d,
  request,
  stationId as stationIdReader,
  type ApiResult,
  type Decoded,
  type MissionId,
} from "@/api";
import { listenerOverlapKey } from "@/features/contacts/listenerOverlap.ts";
import { expiredReader, supersededByReader } from "../lifecycle.ts";
import { base, planRow, stationReader } from "./plans.ts";
import { repairInfoReader } from "../repair-info.ts";

/** Contracts: docs/apogee/api/scheduling.md §4: one plan in detail, with S2 demand and booking. */

/** One conflict / at-risk entry; fields depend on `code`, so the code-specific ones are optional. */
const planIssue = d.object({
  code: d.known(["selected_contacts_overlap", "station_unavailable", "station_degraded"]),
  snapshot_ids: d.cut(d.token, 5_000, "Conflicting pass ids"),
  spacecraft_id: d.optional(d.nullable(d.token)),
  ground_station_id: d.optional(stationIdReader),
  window_id: d.optional(d.token),
  kind: d.optional(d.known(["outage", "maintenance", "degraded"])),
});

const planRef = d.object({ id: d.token, version: d.integer });
const approvalReader = d.nullable(
  d.object({
    decision: d.oneOf(["approved", "rejected"] as const),
    actor,
    at: d.timestamp,
    // free-text: the reviewer's note
    reason: d.nullable(d.string),
    exceptions: d.cut(
      d.object({
        requirement_id: d.token,
        requirement_version: d.nullable(d.integer),
        // free-text: why the admin accepted this gap
        reason: d.string,
      }),
      5_000,
      "Plan approval exceptions",
    ),
  }),
);
const submissionReader = d.nullable(
  d.object({
    round: d.integer,
    actor,
    at: d.timestamp,
    note: d.nullable(d.string),
    unchanged: d.boolean,
  }),
);
const previousRoundReader = d.nullable(
  d.object({
    round: d.integer,
    version: d.integer,
    approval: approvalReader,
    acknowledgements: d.cut(
      d.object({
        requirement_id: d.token,
        // free-text: the approver's reason for accepting the gap
        reason: d.string,
      }),
      5_000,
      "Previous round acknowledgements",
    ),
  }),
);
const executionReader = d.nullable(
  d.object({
    requested: d.integer,
    sent: d.integer,
    never_sent: d.integer,
    confirmed: d.integer,
    uncertain: d.integer,
    rejected: d.integer,
    failed: d.integer,
    /** #793: the providers of the plan's bookings, sorted; the callout names one or says "the providers". */
    // free-text: provider display names, shown as written.
    provider_names: d.cut(d.string, 100, "Plan provider names"),
    /** #355 (#1205): confirmed bookings, and passes skipped because their booking window closed. */
    reserved_count: d.integer,
    skipped_count: d.integer,
  }),
);

const unconfirmedReader = d.nullable(
  d.object({
    window_ms: d.integer,
    booked: d.integer,
    passes: d.cut(
      d.object({
        snapshot_id: d.token,
        // null when the booking has no provider recorded yet (api drift sweep 11-13)
        provider: d.nullable(d.object({ id: d.token, name: d.nullable(d.string) })),
        sent_at: d.timestamp,
      }),
      5_000,
      "Unconfirmed plan passes",
    ),
  }),
);

/** Domain c38bb5de (scheduling.md "Plan detail measures"): LOS → next AOS over the plan's UTC
 * day, edges included; `from`/`to` null only when the day is fully covered. No limit yet. */
export const longestGapReader = d.optional(
  d.nullable(
    d.object({
      seconds: d.integer,
      limit_seconds: d.nullable(d.integer),
      from: d.nullable(d.timestamp),
      to: d.nullable(d.timestamp),
    }),
  ),
);
const freezeProvider = d.object({ id: d.nullable(d.token), name: d.nullable(d.string) });
const expiringProvider = d.object({ provider: freezeProvider, at: d.timestamp });
/** The earliest offer expiry among passes not yet sent (ux: "Next offer expires"); may be past. */
const providerFreezeReader = d.optional(
  d.nullable(
    d.object({
      at: d.timestamp,
      provider: freezeProvider,
      snapshot_id: d.nullable(d.token),
      by_provider: d.optional(d.cut(expiringProvider, 100, "Offer expiry providers")),
    }),
  ),
);

/** Per-pass booking states (api 8e); they add up to the plan's `execution` counts. */
export const bookingStates = [
  "never_sent",
  "confirmed",
  "uncertain",
  "rejected",
  "failed",
] as const;
export type BookingState = (typeof bookingStates)[number];

/** One pass of a plan (`passes[]`), on the detail and on a page of passes. */
const planPassReader = d.object({
  snapshot_id: d.token,
  spacecraft_id: d.nullable(d.token),
  station: stationReader,
  starts_at: d.timestamp,
  ends_at: d.timestamp,
  synthetic: d.boolean,
  locked: d.boolean,
  /** U58 (b), #361: a single-connection listener overlap with another pass; absent before #640. */
  listener_overlap: listenerOverlapKey,
  /** That offer's expiry (domain c38bb5de). */
  expires_at: d.optional(d.nullable(d.timestamp)),
  /**
   * api 8e: this pass's booking in the approved version; null before execution. state is
   * never_sent | confirmed | uncertain | rejected | failed (kept as a token: a new state
   * reads as plain, it doesn't fail the plan). reason `sending` while requesting.
   */
  booking: d.optional(
    d.nullable(
      d.object({
        state: d.knownText(bookingStates),
        // free-text: an open vocabulary (provider codes); words in booking-state.ts with a fallback
        reason: d.optional(d.nullable(d.token)),
        at: d.optional(d.nullable(d.timestamp)),
        /** The provider's own text (ux: appended in quotes). */
        detail: d.optional(d.nullable(d.string)),
        /**
         * #355 (#1205): Cadence skipped it at booking time, its window closed (reason
         * opportunity_expired, detail null).
         */
        skipped: d.boolean,
        retryable: d.optional(d.nullable(d.boolean)),
        retry_after_seconds: d.optional(d.nullable(d.integer)),
        /** Operator resolutions (operator_not_booked / rejected / not_sent): who and when. */
        resolved: d.optional(
          d.nullable(
            d.object({
              // api a6aaa60a: kind comes from the error document and may be absent (shared actor).
              by: actor,
              at: d.timestamp,
            }),
          ),
        ),
      }),
    ),
  ),
});

/** The plan's passes are paged: `passes_page` says how many there are in all (api `GET .../passes`). */
const passesPage = d.object({ total: d.integer, offset: d.integer, limit: d.integer });
const passesPageReader = d.object({
  passes: d.cut(planPassReader, 5_000, "Plan passes"),
  passes_page: passesPage,
});

/** How many passes one request carries; the server's default page. */
const PASSES_PAGE = 500;

export const planDetailReader = d.object({
  ...planRow,
  passes: d.cut(planPassReader, 5_000, "Plan passes"),
  /** The detail carries the first page of passes; `fetchPlan` reads the rest. */
  passes_page: passesPage,
  demand: d.object({
    rule_met: d.integer,
    rule_total: d.integer,
    /** #793 (api #845): U23 coverage counted by the server over the whole plan, at any fleet size. */
    coverage: d.object({
      spacecraft_uncovered: d.integer,
      contacts_short: d.integer,
      gaps: d.integer,
    }),
    spacecraft: d.cut(
      d.object({
        spacecraft_id: d.token,
        rule_met: d.boolean,
        contacts: d.object({ have: d.integer, need: d.nullable(d.integer) }),
        // bound: one entry per distinct failure code, uniq'd (apps/cadence_contact_planning/lib/cadence/contact_planning/contact_plan_overview/demand.ex:101-108); the codes are the closed set in plan-reasons.ts
        reasons: d.array(d.string, 1_000),
        longest_gap: longestGapReader,
        /** Requested uplink legs, not confirmed; `need` null until rules carry a count. */
        uplink_passes: d.optional(
          d.nullable(d.object({ have: d.integer, need: d.nullable(d.integer) })),
        ),
      }),
      5_000,
      "Plan demand spacecraft",
    ),
    rules: d.cut(
      d.object({
        requirement_id: d.token,
        version: d.integer,
        spacecraft_id: d.nullable(d.token),
        text: d.string,
        source: d.known(["requirement", "template"]),
        window: d.object({ from: d.nullable(d.timestamp), to: d.nullable(d.timestamp) }),
      }),
      5_000,
      "Plan demand rules",
    ),
  }),
  provider_freeze: providerFreezeReader,
  unmet: d.cut(
    d.object({
      requirement_id: d.token,
      requirement_version: d.integer,
      spacecraft_id: d.nullable(d.token),
      why: d.cut(d.string, 1_000, "Unmet reasons"),
    }),
    5_000,
    "Plan unmet requirements",
  ),
  /** `selected_contacts_overlap` (spacecraft_id) or `station_unavailable` (station window, U26). Both block. */
  conflicts: d.cut(planIssue, 5_000, "Plan conflicts"),
  /** `station_degraded`: passes inside a degraded window; a warning only (U26). */
  at_risk: (value: unknown, path?: string) =>
    value === undefined ? [] : d.cut(planIssue, 5_000, "Plan at-risk passes")(value, path),
  /**
   * api cf3cd37a: counts of the approved version's bookings; null before there are any.
   * requested = sent + never_sent; sent = confirmed + uncertain + rejected + failed.
   */
  execution: (value: unknown, path?: string) =>
    value === undefined ? null : executionReader(value, path),
  /** api 97523716: the latest decision on this version (a sent-back plan shows the rejection). */
  /** U36 (api 75e84d5d): the round that submitted this version. */
  submission: (value: unknown, path?: string) =>
    value === undefined ? null : submissionReader(value, path),
  /** U36: the round before (who sent it back, why, and the author's gap reasons then). */
  previous_round: (value: unknown, path?: string) =>
    value === undefined ? null : previousRoundReader(value, path),
  approval: (value: unknown, path?: string) =>
    value === undefined ? null : approvalReader(value, path),
  /** qa #30: the day's repair chain, root first then each applied repair; null on older servers. */
  chain: (value: unknown, path?: string) =>
    value === undefined ? null : d.cut(planRef, 100, "Plan repair chain")(value, path),
  /**
   * qa #30: the id of the plan a new Re-plan starts from (latest applied repair, else the root).
   * The server sends a bare id; an `{id, version}` object is accepted too (the doc doesn't say).
   */
  chain_head: (value: unknown, path?: string): string | null => {
    if (value === undefined || value === null) return null;
    return typeof value === "string" ? d.token(value, path) : planRef(value, path).id;
  },
  /** U30 (api b122f667): placed bookings unanswered past the window, on any state; else null. */
  unconfirmed: (value: unknown, path?: string) =>
    value === undefined ? null : unconfirmedReader(value, path),
  /** U73 A10 (api 7a83a958b): the plan's newest version, for an older version's banner. */
  latest_version: d.optional(d.nullable(d.integer)),
  /** U61: the plan that replaced this one (a newer plan for the day); absent on older servers. */
  superseded_by: (value: unknown, path?: string) =>
    value === undefined ? null : supersededByReader(value, path),
  /** U76 (api 1a5976482): what a re-plan started now would cover; optional until it ships. */
  repair: d.optional(d.nullable(repairInfoReader)),
  /**
   * #257 (api): the mission's approval setting at read time. `direct` ("Applies without approval")
   * gives an org admin the one act; `independent`, absent or unknown: Request approval (U97).
   */
  approval_setting: d.optional(d.nullable(d.knownText(["direct", "independent"] as const))),
  /**
   * #273 (api's final shape): the selected passes whose booking window has closed, read before
   * deciding (null: none); `expired_digest` goes back unchanged on approve (opaque, never computed
   * here); `next_expiry_at`: when the server's set next changes (margin applied), for the live line.
   */
  expired: d.optional(expiredReader),
  expired_digest: d.optional(d.string),
  next_expiry_at: d.optional(d.nullable(d.timestamp)),
});
export type PlanDetail = Decoded<typeof planDetailReader>;
export type PlanIssue = PlanDetail["conflicts"][number];
export type PlanPass = PlanDetail["passes"][number];

export async function fetchPlan(
  missionId: MissionId,
  planId: string,
  signal?: AbortSignal,
  /** U73 A10: an older version, read-only (`?version=N`); the current one when absent. */
  version?: number | null,
): Promise<ApiResult<PlanDetail>> {
  const q = version != null ? `?version=${version}` : "";
  const first = await request(
    `${base(missionId)}/${encodeURIComponent(planId)}${q}`,
    planDetailReader,
    signal ? { signal } : {},
  );
  if (!first.ok) return first;
  return withAllPasses(missionId, planId, version ?? null, first.value, signal);
}

/**
 * The plan K1 opens for a day (QA-5403): the server picks it (`GET /contact-plans/current`), so this
 * read starts with the day's plans and not after them. `null` is a day with no plan to open. The
 * rest of its passes are read as for `fetchPlan`.
 */
export async function fetchCurrentPlan(
  missionId: MissionId,
  day: string,
  signal?: AbortSignal,
  version?: number | null,
): Promise<ApiResult<PlanDetail | null>> {
  const v = version != null ? `&version=${version}` : "";
  const first = await request(
    `${base(missionId)}/current?day=${encodeURIComponent(day)}${v}`,
    d.object({ plan: d.nullable(planDetailReader) }),
    signal ? { signal } : {},
  );
  if (!first.ok) return first;
  const plan = first.value.plan;
  if (!plan) return { ok: true, value: null };
  return withAllPasses(missionId, plan.id, version ?? null, plan, signal);
}

/** Pages of a plan's passes read at once after the first (DEC-R52-2). */
export const PLAN_PASS_PARALLEL = 6;

/**
 * The detail's passes are its first page. The Gantt draws the whole plan, so the rest are read
 * (`GET .../passes`, one page each). The detail's `passes_page.total` says how many there are, so
 * the offsets are known up front and read `PLAN_PASS_PARALLEL` at a time, in order (DEC-R52-2): serial
 * depth is 1 + ceil(pages / 6), not the page count. A failed page fails the read, so the screen
 * shows the retry and never a plan with passes missing.
 */
export async function withAllPasses<
  T extends {
    passes: readonly PlanPass[];
    passes_page: { total: number; offset: number; limit: number };
  },
>(
  missionId: MissionId,
  planId: string,
  version: number | null,
  plan: T,
  signal?: AbortSignal,
): Promise<ApiResult<T>> {
  const total = plan.passes_page.total;
  const offsets: number[] = [];
  for (let o = plan.passes_page.offset + plan.passes_page.limit; o < total; o += PASSES_PAGE)
    offsets.push(o);
  const v = version != null ? `&version=${version}` : "";
  const pageAt = (offset: number) =>
    request(
      `${base(missionId)}/${encodeURIComponent(planId)}/passes?offset=${offset}&limit=${PASSES_PAGE}${v}`,
      passesPageReader,
      signal ? { signal } : {},
    );
  const passes: PlanPass[] = [...plan.passes];
  for (let i = 0; i < offsets.length; i += PLAN_PASS_PARALLEL) {
    const pages = await Promise.all(offsets.slice(i, i + PLAN_PASS_PARALLEL).map(pageAt));
    for (const page of pages) {
      if (!page.ok) return page;
      passes.push(...page.value.passes);
    }
  }
  return { ok: true, value: { ...plan, passes } };
}
