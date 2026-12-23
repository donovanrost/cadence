/**
 * The route table the crawler works from: one row per named route of the real console router,
 * dumped by `e2e/support/crawl-routes.test.ts` (run under `vp test --mode production`, so the
 * dev-only `kit` route is absent exactly as in the built console). Pure types and the parser of
 * vue-router path patterns; nothing here touches a browser or the network.
 */

export type ParamKind =
  /** `:tab(a|b|c)`: a closed set of segments; every alternative is a different screen. */
  | { readonly kind: "enum"; readonly values: readonly string[] }
  /** `:scId(\d+)`. */
  | { readonly kind: "numeric" }
  /** `:id`: any segment. */
  | { readonly kind: "free" }
  /** `:pathMatch(.*)*`: the catch-all of the not-found screen. */
  | { readonly kind: "rest" };

export type RouteParam = Readonly<{ name: string; optional: boolean }> & ParamKind;

export type RouteRow = Readonly<{
  name: string;
  /** vue-router's full pattern, e.g. `/:org/:mission/fleet/:scId(\d+)/:tab(investigate|...)?`. */
  path: string;
  mode: string | null;
  public: boolean;
  /** The record redirects (no screen of its own): the crawl asserts where it ends. */
  redirect: boolean;
  params: readonly RouteParam[];
}>;

const PARAM = /:([A-Za-z_]\w*)(?:\(((?:[^()\\]|\\.)*)\))?([?*+]?)/g;

/** Parses the parameters of a vue-router path pattern, in order of appearance. */
export function parseParams(path: string): RouteParam[] {
  const found: RouteParam[] = [];
  for (const match of path.matchAll(PARAM)) {
    const name = match[1] ?? "";
    const pattern = match[2];
    const modifier = match[3] ?? "";
    const optional = modifier === "?" || modifier === "*";
    if (pattern === ".*") found.push({ name, optional, kind: "rest" });
    else if (pattern === "\\d+") found.push({ name, optional, kind: "numeric" });
    else if (pattern !== undefined && /^[\w-]+(\|[\w-]+)*$/.test(pattern))
      found.push({ name, optional, kind: "enum", values: pattern.split("|") });
    else if (pattern === undefined) found.push({ name, optional, kind: "free" });
    else
      throw new Error(`route parameter :${name}(${pattern}) has a pattern the crawler can't read`);
  }
  return found;
}

/** Substitutes concrete segments into a pattern; an omitted optional parameter drops its segment. */
export function buildPath(
  path: string,
  values: Readonly<Record<string, string | undefined>>,
): string {
  const filled = path.replace(PARAM, (_whole, name: string, _pattern, modifier: string) => {
    const value = values[name];
    if (value === undefined) {
      if (modifier === "?" || modifier === "*") return "";
      throw new Error(`no value for required parameter :${name} of ${path}`);
    }
    // The catch-all carries whole segments; every other value is one.
    return name === "pathMatch" ? value : encodeURIComponent(value);
  });
  return filled.replace(/\/{2,}/g, "/").replace(/(.)\/$/, "$1");
}
