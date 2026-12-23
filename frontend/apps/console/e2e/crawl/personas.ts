import type { PersonaKey } from "../support/env.ts";
import type { RouteRow } from "./route-table.ts";

/** The crawled personas (D1 section 3.1). `second` and `orgAdmin2` duplicate `operator` and `orgAdmin`. */
export type CrawlPersona = "orgAdmin" | "operator" | "admin" | "anonymous";

export const CRAWL_PERSONAS: readonly CrawlPersona[] = [
  "orgAdmin",
  "operator",
  "admin",
  "anonymous",
];

/** The saved-session persona a crawl persona signs in as; `anonymous` has none. */
export const SESSION_OF: Readonly<Record<CrawlPersona, PersonaKey | null>> = {
  orgAdmin: "orgAdmin",
  operator: "operator",
  admin: "admin",
  anonymous: null,
};

/** Personas the crawl does not visit, and the crawled persona whose capability set they must equal. */
export const REPRESENTED_BY: Readonly<Partial<Record<PersonaKey, CrawlPersona>>> = {
  second: "operator",
  orgAdmin2: "orgAdmin",
};

/** What a persona holds that decides which gates it meets. */
export type Holds = Readonly<{
  /** organization_admin (or platform admin) in the demo organization. */
  organizationAdmin: boolean;
  /** Platform admin mode is on in the session. */
  adminMode: boolean;
  /** A member of the demo organization and mission (so org and mission routes are reachable). */
  member: boolean;
  signedIn: boolean;
}>;

/** What each persona is expected to hold; `prepare` compares this with `GET /session` and fails on a difference. */
export const EXPECTED_HOLDS: Readonly<Record<CrawlPersona, Holds>> = {
  orgAdmin: { organizationAdmin: true, adminMode: false, member: true, signedIn: true },
  operator: { organizationAdmin: false, adminMode: false, member: true, signedIn: true },
  // The env admin is an organization_admin of the demo organization too (its session lists the
  // role), but the crawl visits it only outside org and mission scope: `member` is the crawl's
  // policy, not a capability. Org and mission screens are crawled as orgAdmin.
  admin: { organizationAdmin: true, adminMode: true, member: false, signedIn: true },
  anonymous: { organizationAdmin: false, adminMode: false, member: false, signedIn: false },
};

/** A gate a route puts on its visitors. `match` is on the route name. */
type Gate = Readonly<{ match: RegExp; needs: "organizationAdmin" | "adminMode"; reason: string }>;

/**
 * The gating expectation table (D1 section 3.3): the one hand-written part of the persona logic.
 * A gate the page shows that this table does not predict is `unexpected-gate`; a predicted gate the
 * page does not show is `missing-gate`. Both fail the visit loudly. D1 predicted every `org.*` screen
 * gated for a member; the first crawl showed only these three are (the others, e.g. the people list,
 * the missions list and settings, render for a member), so the table names them.
 */
export const GATES: readonly Gate[] = [
  {
    match: /^(org\.audit|org\.people\.service|org\.provider-accounts)$/,
    needs: "organizationAdmin",
    reason: "this org screen's reads are for organization admins",
  },
  { match: /^admin(\.|$)/, needs: "adminMode", reason: "platform administration needs admin mode" },
];

export type Applies =
  | { readonly visit: true; readonly gated: boolean; readonly reason: string | null }
  | { readonly visit: false; readonly skip: string };

/** Routes a signed-in non-member (the env admin) can open: outside org and mission scope. */
const outsideScope = (route: RouteRow): boolean => !route.path.startsWith("/:org");

/**
 * Whether `persona` visits `route`, and if so whether the page should be gated for it.
 * Absent routes are recorded as skipped with the reason (D1 section 3.3), never silently dropped.
 */
export function applies(persona: CrawlPersona, route: RouteRow): Applies {
  const holds = EXPECTED_HOLDS[persona];
  if (persona === "anonymous")
    return route.public
      ? { visit: true, gated: false, reason: null }
      : { visit: false, skip: "signed-in route" };
  if (route.public) return { visit: false, skip: "public sign-in screen" };
  if (!holds.member && !outsideScope(route)) return { visit: false, skip: "no membership" };
  // A member's gate on platform administration is proved once, by `admin.organizations`.
  if (!holds.adminMode && /^admin(\.|$)/.test(route.name) && route.name !== "admin.organizations")
    return { visit: false, skip: "gate probed by admin.organizations" };
  const gate = GATES.find((g) => g.match.test(route.name));
  if (gate && !holds[gate.needs]) return { visit: true, gated: true, reason: gate.reason };
  return { visit: true, gated: false, reason: null };
}
