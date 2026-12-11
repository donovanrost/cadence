import { isKnown } from "@/api";
import type { StageOp } from "@/features/changes/index.ts";
import type { RoutingRule } from "./detail.ts";

/**
 * U79: a spacecraft's extra route (domain's `spacecraft_route` kind), on Setup › Spacecraft › one
 * › Routing. Tags come from the read's `origin`; Edit and Remove… key on `route_id`.
 */
export type RouteTag = Readonly<{ label: "From profile" | "This spacecraft only" }>;

/** The tag for a rule; null when the server doesn't say (older server, or a new origin). */
export function routeTag(rule: RoutingRule): RouteTag | null {
  const origin = rule.origin;
  if (origin === undefined || !isKnown(origin)) return null;
  return origin === "profile" ? { label: "From profile" } : { label: "This spacecraft only" };
}

/** The extra route a row belongs to, when it can be edited and removed here. */
export const extraRouteId = (rule: RoutingRule): string | null =>
  rule.origin === "spacecraft" ? (rule.route_id ?? null) : null;

/**
 * The rows that carry Edit / Remove…, each with its extra route: the first leg row of each route
 * (its two legs are two rows with the same route_id; one pair of actions per route).
 */
export function actionRows(rules: readonly RoutingRule[]): ReadonlyMap<string, string> {
  const seen = new Set<string>();
  const rows = new Map<string, string>();
  for (const rule of rules) {
    const id = extraRouteId(rule);
    if (id === null || seen.has(id)) continue;
    seen.add(id);
    rows.set(rule.id, id);
  }
  return rows;
}

/** A station in the summary's words (U25: names, never ids): its code, else its name. */
export function stationWord(
  station: Readonly<{ code: string | null; name: string | null }> | null | undefined,
): string {
  return station?.code || station?.name || "a removed station";
}

/** U79 change-set lines: "Add extra route INU · EARENDIL-389". */
export const routeSummary = (
  verb: "Add" | "Edit" | "Remove",
  station: string,
  spacecraft: string,
): string => `${verb} extra route ${station} · ${spacecraft}`;

/**
 * U79 Edit / Remove lines (ux): a named route quotes its rendered name, so two routes at one station
 * read apart ('Edit extra route “Fairbanks (Demo) — uplink” · EARENDIL-389'). A name that is the
 * default '<station> · <spacecraft>' reads as unnamed (the station form), and a name that already
 * holds the spacecraft's doesn't repeat it.
 */
export function routeChangeSummary(
  verb: "Edit" | "Remove",
  renderedName: string | null,
  station: string,
  spacecraft: string,
): string {
  const name = renderedName?.trim() ?? "";
  if (name === "" || name === `${station} · ${spacecraft}`)
    return routeSummary(verb, station, spacecraft);
  return name.includes(spacecraft)
    ? `${verb} extra route “${name}”`
    : `${verb} extra route “${name}” · ${spacecraft}`;
}

export const removeRouteOp = (routeId: string): StageOp => ({
  kind: "spacecraft_route",
  action: "delete",
  entity_id: routeId,
});
