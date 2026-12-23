import { describe, expect, it } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { followRouter, pagePattern, routeSlugs, viewName } from "./views.ts";

const stub = { template: "<i />" };
const router = createRouter({
  history: createMemoryHistory("/console/"),
  routes: [
    { path: "/:org/:mission/fleet", name: "ops.fleet", component: stub },
    { path: "/:pathMatch(.*)*", component: stub },
  ],
});

describe("views", () => {
  it("names a view by route name and a page by pattern, never by params", async () => {
    await router.push("/acme/m-one/fleet?q=secret");
    const route = router.currentRoute.value;
    expect(viewName(route)).toBe("ops.fleet");
    expect(pagePattern(route)).toBe("/:org/:mission/fleet");
    expect(routeSlugs(route)).toEqual({ org: "acme", mission: "m-one" });
  });

  it("falls back to unknown for an unnamed route", async () => {
    await router.push("/nowhere");
    expect(viewName(router.currentRoute.value)).toBe("unknown");
    expect(routeSlugs(router.currentRoute.value)).toEqual({});
  });

  it("sets the view for the first resolved route and each later one", async () => {
    const seen: string[] = [];
    followRouter(router, (name) => seen.push(name));
    await router.push("/acme/m-one/fleet");
    await router.isReady();
    expect(seen).toContain("ops.fleet");
  });
});
