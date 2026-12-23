import { createMemoryHistory, createRouter } from "vue-router";
import { afterEach, describe, expect, it } from "vite-plus/test";
import { consoleRouteNames } from "@/router/route-names.ts";
import { screenClass } from "./classes.ts";
import { installScreenTracking } from "./install.ts";
import { setActiveScreenTracker } from "./scope.ts";

const component = { render: () => null };

describe("installScreenTracking", () => {
  afterEach(() => {
    setActiveScreenTracker(null);
    document.body.removeAttribute("data-screen-seq");
  });

  it("takes nav-start and opens an epoch on push, query-only, and popstate navigations", async () => {
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [
        { path: "/a", name: "a", component },
        { path: "/b", name: "b", component },
      ],
    });
    const marks: string[] = [];
    const original = performance.mark.bind(performance);
    performance.mark = ((name: string, options?: PerformanceMarkOptions) => {
      marks.push(name);
      return original(name, options);
    }) as typeof performance.mark;
    try {
      installScreenTracking(router);
      await router.push("/a");
      await router.push("/b");
      expect(document.body.getAttribute("data-screen-seq")).toBe("2");
      await router.push("/b?x=1");
      expect(document.body.getAttribute("data-screen-seq")).toBe("2");
      router.back(); // popstate to /b: the query changed back, no epoch
      await new Promise((resolve) => setTimeout(resolve, 20));
      expect(document.body.getAttribute("data-screen-seq")).toBe("2");
      router.back(); // popstate to /a
      await new Promise((resolve) => setTimeout(resolve, 20));
      expect(document.body.getAttribute("data-screen-seq")).toBe("3");
      expect(marks.filter((m) => m === "nav-start")).toHaveLength(5);
    } finally {
      performance.mark = original;
    }
  });
});

describe("screenClass", () => {
  it("gives every route name a class", () => {
    for (const name of Object.keys(consoleRouteNames) as (keyof typeof consoleRouteNames)[])
      expect(["ops", "setup", "admin", "data"]).toContain(screenClass(name));
  });

  it("puts the data screens in data and org screens in setup", () => {
    expect(screenClass("ops.timeline")).toBe("data");
    expect(screenClass("org.people")).toBe("setup");
    expect(screenClass("ops.commands.new")).toBe("ops");
    expect(screenClass("account")).toBe("admin");
  });
});
