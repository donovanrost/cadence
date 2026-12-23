import type { RouteLocationNormalizedLoaded, Router } from "vue-router";

/** Views are named by route name: never a path, a param or a query (F1 design section 4). */
export function viewName(route: Pick<RouteLocationNormalizedLoaded, "name">): string {
  return typeof route.name === "string" ? route.name : "unknown";
}

/** The route record's own pattern (`/:org/:mission/fleet`); params never appear. */
export function pagePattern(
  route: Pick<RouteLocationNormalizedLoaded, "matched" | "path">,
): string {
  return route.matched.at(-1)?.path ?? "/";
}

/** The org and mission slugs of the current route, for scrubbing. */
export function routeSlugs(route: Pick<RouteLocationNormalizedLoaded, "params">): {
  org?: string;
  mission?: string;
} {
  const params: Readonly<Record<string, unknown>> = route.params;
  const { org, mission } = params;
  return {
    ...(typeof org === "string" ? { org } : {}),
    ...(typeof mission === "string" ? { mission } : {}),
  };
}

/** Calls `setView` for the current route once the first navigation resolved, then for every later one. */
export function followRouter(router: Router, setView: (name: string) => void) {
  void router.isReady().then(() => setView(viewName(router.currentRoute.value)));
  router.afterEach((to, _from, failure) => {
    if (!failure) setView(viewName(to));
  });
}
