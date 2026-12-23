import { writeFileSync } from "node:fs";
import { beforeAll, describe, expect, it, vi } from "vite-plus/test";
import { DATA_ROUTES } from "../crawl/classes.ts";
import { parseParams, type RouteRow } from "../crawl/route-table.ts";

type RouterModule = Readonly<{
  createConsoleRouter: () => Readonly<{
    getRoutes: () => readonly Readonly<{
      name?: string | symbol | undefined;
      path: string;
      meta: Readonly<Record<string, unknown>>;
      redirect?: unknown;
    }>[];
  }>;
}>;

/**
 * The real router's route table, as the crawler reads it (D2a). The router is imported with
 * `import.meta.env.DEV` off, as in the built console (`kit` is registered only in dev): the flag is
 * read when the router module loads, so the module is loaded after the stub. `CRAWL_DUMP_ROUTES=<path>`
 * writes the table.
 */
async function routeTable(): Promise<RouteRow[]> {
  vi.stubEnv("DEV", false);
  vi.stubEnv("PROD", true);
  vi.resetModules();
  // A variable specifier on purpose: this file belongs to the Node e2e project, which must not
  // compile the app (tsconfig.node.json lists no `src/`), so the router is loaded only at run time.
  const specifier = "../../src/router/index.ts";
  const { createConsoleRouter } = (await import(/* @vite-ignore */ specifier)) as RouterModule;
  return createConsoleRouter()
    .getRoutes()
    .flatMap((record): RouteRow[] => {
      if (typeof record.name !== "string") return [];
      const mode = record.meta["mode"];
      return [
        {
          name: record.name,
          path: record.path,
          mode: typeof mode === "string" ? mode : null,
          public: record.meta["public"] === true,
          redirect: record.redirect !== undefined,
          params: parseParams(record.path),
        },
      ];
    })
    .sort((a, b) => a.name.localeCompare(b.name));
}

describe("the crawler's route table", () => {
  let table: RouteRow[] = [];
  beforeAll(async () => {
    table = await routeTable();
  });

  it("is the production router: the dev-only kit screen is absent", () => {
    expect(table.map((r) => r.name)).not.toContain("kit");
  });

  it("names every route once", () => {
    const names = table.map((r) => r.name);
    expect(new Set(names).size).toBe(names.length);
    expect(names.length).toBeGreaterThan(70);
  });

  it("knows every data-class route", () => {
    const names = table.map((r) => r.name);
    for (const name of DATA_ROUTES) expect(names, name).toContain(name);
  });

  it("dumps the table when asked", () => {
    const out = process.env["CRAWL_DUMP_ROUTES"];
    if (out) writeFileSync(out, `${JSON.stringify(table, null, 2)}\n`);
    expect(table.length).toBeGreaterThan(0);
  });
});
