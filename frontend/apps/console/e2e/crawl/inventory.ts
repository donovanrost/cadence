import { classOf, type ScreenClass } from "./classes.ts";
import { applies, CRAWL_PERSONAS, type CrawlPersona } from "./personas.ts";
import { buildPath, type RouteParam, type RouteRow } from "./route-table.ts";

/**
 * The inventory: every (route variant, persona) the crawl visits, generated from the router's own
 * route table plus the parameters the REST API provided (D1 section 2). A new route needs no edit
 * here: it appears in the table, its class comes from `meta.mode`, and its parameters are filled by
 * kind. A parameter with no filler and no registered exemption throws, naming the route.
 */

/** Routes that end on another screen, and the route name the ready mark must then carry. */
export const REDIRECTS: Readonly<Record<string, string>> = {
  home: "ops.now",
  "org.home": "ops.now",
  "mission.home": "ops.now",
  "ops.contact": "ops.contacts",
  "setup.catalog.database": "setup.catalog",
  admin: "admin.organizations",
};

/** Routes an anonymous visitor is sent away from, and where (no-org is for a signed-in user with no organization). */
export const ANONYMOUS_REDIRECTS: Readonly<Record<string, string>> = {
  "auth.no-org": "auth.sign-in",
};

/** An enum route whose bare form renders the same screen as one alternative: bare is not visited. */
export const BARE_IS_ALT: Readonly<Record<string, string>> = {
  "ops.spacecraft": "investigate",
  "setup.spacecraft.new": "source",
  "setup.spacecraft.configuration": "overview",
};

/** Optional free segments with no list endpoint to draw from: bare only, and why. */
export const UNFILLED_OPTIONAL: Readonly<Record<string, string>> = {
  "org.settings:section": "a settings section name, not an entity: the section list is the screen",
  "setup.settings:section": "a settings section name, not an entity",
  "setup.profile:section": "a profile tab name, not an entity",
  "ops.dashboard.settings:tab": "a settings tab name, not an entity",
  "setup.catalog.import:importId": "an import run id; the bare screen is the importer",
};

/** The constant that fills the not-found catch-all. */
export const NOT_FOUND_PATH = "qa-crawl/no/such/screen";

export type Visit = Readonly<{
  /** Stable across runs and ids: `ops.spacecraft[tab=telemetry]`, `setup.stations[id]`. */
  id: string;
  route: string;
  persona: CrawlPersona;
  class: ScreenClass;
  kind: "screen" | "redirect" | "public";
  /** The concrete path under the console's base (`/console`). */
  path: string;
  /** The route name the ready mark must carry (differs from `route` for a redirect). */
  finalRoute: string;
  /** Whether this persona's session should meet a gate here (D1 3.3). */
  expectGated: boolean;
  gateReason: string | null;
}>;

export type Skipped = Readonly<{ route: string; persona: CrawlPersona; reason: string }>;

export type Inventory = Readonly<{ visits: readonly Visit[]; skipped: readonly Skipped[] }>;

/** `route:param` keys of every parameter a filler must supply, with whether the route can do without. */
export type Need = Readonly<{ route: string; param: RouteParam; optional: boolean }>;

const SCOPE_PARAMS = new Set(["org", "mission", "pathMatch"]);

/** The parameters the inventory cannot build without a value, in route order. Throws for an unregistered optional. */
export function needs(table: readonly RouteRow[], hasFiller: (key: string) => boolean): Need[] {
  const out: Need[] = [];
  for (const route of table) {
    for (const param of route.params) {
      if (SCOPE_PARAMS.has(param.name) || param.kind === "enum") continue;
      const key = `${route.name}:${param.name}`;
      if (hasFiller(key)) out.push({ route: route.name, param, optional: param.optional });
      else if (param.optional && key in UNFILLED_OPTIONAL) continue;
      else
        throw new Error(
          `route ${route.name} has parameter :${param.name} with no filler; add one in e2e/crawl/fill.ts` +
            (param.optional ? " or register it in UNFILLED_OPTIONAL with a reason" : ""),
        );
    }
  }
  return out;
}

type Variant = Readonly<{ values: Readonly<Record<string, string | undefined>>; label: string }>;

/** One route's variants (D1 2.2): the product of what each parameter can be. */
export function variants(
  route: RouteRow,
  filled: Readonly<Record<string, string>>,
  scope: Readonly<{ org: string; mission: string }>,
): Variant[] {
  let acc: Variant[] = [
    { values: { org: scope.org, mission: scope.mission, pathMatch: NOT_FOUND_PATH }, label: "" },
  ];
  for (const param of route.params) {
    if (SCOPE_PARAMS.has(param.name)) continue;
    const key = `${route.name}:${param.name}`;
    let options: { value: string | undefined; tag: string | null }[];
    if (param.kind === "enum") {
      options = param.values.map((v) => ({ value: v, tag: `${param.name}=${v}` }));
      if (param.optional && BARE_IS_ALT[route.name] === undefined)
        options.unshift({ value: undefined, tag: null });
    } else {
      const value = filled[key];
      if (value === undefined) {
        if (!param.optional) throw new Error(`no value filled for ${key}`);
        options = [{ value: undefined, tag: null }];
      } else {
        // A filled optional segment is a second screen (the detail beside the list); required: the only one.
        options = [{ value, tag: param.optional ? param.name : null }];
        if (param.optional) options.unshift({ value: undefined, tag: null });
      }
    }
    acc = acc.flatMap((a) =>
      options.map((o) => ({
        values: { ...a.values, [param.name]: o.value },
        label: o.tag === null ? a.label : a.label === "" ? o.tag : `${a.label},${o.tag}`,
      })),
    );
  }
  return acc;
}

export function visitId(route: string, label: string): string {
  return label === "" ? route : `${route}[${label}]`;
}

/** Expands the table into visits for `personas` (all four by default). */
export function buildInventory(
  table: readonly RouteRow[],
  filled: Readonly<Record<string, string>>,
  scope: Readonly<{ org: string; mission: string }>,
  personas: readonly CrawlPersona[] = CRAWL_PERSONAS,
  /** `route:param` to the reason it is known to be unfillable (KNOWN_UNFILLABLE): those routes are skipped, named. */
  unfillable: Readonly<Record<string, string>> = {},
): Inventory {
  const visits: Visit[] = [];
  const skipped: Skipped[] = [];
  for (const route of table) {
    if (route.redirect && REDIRECTS[route.name] === undefined)
      throw new Error(
        `route ${route.name} redirects but has no entry in REDIRECTS (e2e/crawl/inventory.ts)`,
      );
    const blocked = route.params.find(
      (p) => !p.optional && `${route.name}:${p.name}` in unfillable,
    );
    if (blocked) {
      for (const persona of personas)
        if (applies(persona, route).visit)
          skipped.push({
            route: route.name,
            persona,
            reason: `unfillable: ${unfillable[`${route.name}:${blocked.name}`] ?? ""}`,
          });
      continue;
    }
    const kind = route.public
      ? "public"
      : REDIRECTS[route.name] !== undefined
        ? "redirect"
        : "screen";
    for (const variant of variants(route, filled, scope)) {
      const path = `/console${buildPath(route.path, variant.values)}`;
      for (const persona of personas) {
        const verdict = applies(persona, route);
        if (!verdict.visit) {
          if (variant.label === "")
            skipped.push({ route: route.name, persona, reason: verdict.skip });
          continue;
        }
        visits.push({
          id: visitId(route.name, variant.label),
          route: route.name,
          persona,
          class: classOf(route, variant.values),
          kind: persona === "anonymous" && route.name in ANONYMOUS_REDIRECTS ? "redirect" : kind,
          path,
          finalRoute:
            (persona === "anonymous" ? ANONYMOUS_REDIRECTS[route.name] : undefined) ??
            REDIRECTS[route.name] ??
            route.name,
          expectGated: verdict.gated,
          gateReason: verdict.reason,
        });
      }
    }
  }
  return { visits, skipped };
}
