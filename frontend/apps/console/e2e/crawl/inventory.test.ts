import { describe, expect, it } from "vite-plus/test";
import { classOf } from "./classes.ts";
import { buildInventory, needs, variants } from "./inventory.ts";
import { applies } from "./personas.ts";
import { buildPath, parseParams, type RouteRow } from "./route-table.ts";

const row = (name: string, path: string, over: Partial<RouteRow> = {}): RouteRow => ({
  name,
  path,
  mode: "ops",
  public: false,
  redirect: false,
  params: parseParams(path),
  ...over,
});

const scope = { org: "reflect-orbital", mission: "earendil" };

describe("parseParams", () => {
  it("reads enum, numeric, free and optional segments", () => {
    expect(parseParams("/:org/:mission/fleet/:scId(\\d+)/:tab(investigate|telemetry)?")).toEqual([
      { name: "org", optional: false, kind: "free" },
      { name: "mission", optional: false, kind: "free" },
      { name: "scId", optional: false, kind: "numeric" },
      { name: "tab", optional: true, kind: "enum", values: ["investigate", "telemetry"] },
    ]);
  });
  it("reads the range segment of a compare route", () => {
    const names = parseParams("/:org/:mission/setup/revisions/r:from(\\d+)...r:to(\\d+)").map(
      (p) => p.name,
    );
    expect(names).toEqual(["org", "mission", "from", "to"]);
  });
  it("reads the not-found catch-all", () => {
    expect(parseParams("/:pathMatch(.*)*")).toEqual([
      { name: "pathMatch", optional: true, kind: "rest" },
    ]);
  });
  it("refuses a pattern it can't read", () => {
    expect(() => parseParams("/x/:id([a-z]+)")).toThrow(/can't read/);
  });
});

describe("buildPath", () => {
  it("fills, drops omitted optionals and encodes", () => {
    const path = "/:org/:mission/setup/stations/:stationId?";
    expect(buildPath(path, { org: "a", mission: "b", stationId: undefined })).toBe(
      "/a/b/setup/stations",
    );
    expect(buildPath(path, { org: "a", mission: "b", stationId: "x y" })).toBe(
      "/a/b/setup/stations/x%20y",
    );
  });
  it("names a required parameter with no value", () => {
    expect(() => buildPath("/:org/:id", { org: "a" })).toThrow(/:id/);
  });
  it("keeps the catch-all's own slashes", () => {
    expect(buildPath("/:pathMatch(.*)*", { pathMatch: "a/b/c" })).toBe("/a/b/c");
  });
});

describe("variants (D1 2.2)", () => {
  const spacecraft = row(
    "ops.spacecraft",
    "/:org/:mission/fleet/:scId(\\d+)/:tab(investigate|telemetry|uplink)?",
  );
  it("makes one visit per enum alternative and none for a bare alias", () => {
    const labels = variants(spacecraft, { "ops.spacecraft:scId": "7" }, scope).map((v) => v.label);
    expect(labels).toEqual(["tab=investigate", "tab=telemetry", "tab=uplink"]);
  });
  it("makes the bare form and the filled form of an optional entity segment", () => {
    const stations = row("setup.stations", "/:org/:mission/setup/stations/:stationId?", {
      mode: "setup",
    });
    const labels = variants(stations, { "setup.stations:stationId": "s1" }, scope).map(
      (v) => v.label,
    );
    expect(labels).toEqual(["", "stationId"]);
  });
  it("adds bare to an enum with no alias", () => {
    const request = row(
      "ops.commands.request",
      "/:org/:mission/commands/:requestId/:view(review|uplink)?",
    );
    const labels = variants(request, { "ops.commands.request:requestId": "g1" }, scope).map(
      (v) => v.label,
    );
    expect(labels).toEqual(["", "view=review", "view=uplink"]);
  });
  it("fails loudly for a required parameter nobody filled", () => {
    const person = row("org.people.person", "/:org/:mission/org/people/:userId", { mode: "setup" });
    expect(() => variants(person, {}, scope)).toThrow(/org.people.person:userId/);
  });
});

describe("needs", () => {
  const has = (key: string) => key === "a.b:id";
  it("lists the parameters a filler must supply, not enums or scope", () => {
    const table = [row("a.b", "/:org/:mission/x/:id/:tab(a|b)?")];
    expect(needs(table, has).map((n) => `${n.route}:${n.param.name}`)).toEqual(["a.b:id"]);
  });
  it("fails for a new parameter with no filler and no exemption", () => {
    expect(() => needs([row("c.d", "/:org/:mission/y/:thing")], has)).toThrow(
      /c\.d.*:thing.*no filler/,
    );
  });
  it("fails for a new optional segment not in UNFILLED_OPTIONAL", () => {
    expect(() => needs([row("c.d", "/:org/:mission/y/:thing?")], has)).toThrow(/UNFILLED_OPTIONAL/);
  });
  it("accepts a registered exemption", () => {
    expect(needs([row("org.settings", "/:org/org/settings/:section?")], has)).toEqual([]);
  });
});

describe("buildInventory", () => {
  const table = [
    row("ops.now", "/:org/:mission/now"),
    row("org.audit", "/:org/org/audit", { mode: "setup" }),
    row("admin.organizations", "/admin/organizations", { mode: "admin" }),
    row("admin.runtime", "/admin/runtime", { mode: "admin" }),
    row("auth.sign-in", "/sign-in", { mode: null, public: true }),
    row("mission.home", "/:org/:mission", { mode: null, redirect: true }),
  ];
  const inv = buildInventory(table, {}, scope);
  const has = (route: string, persona: string) =>
    inv.visits.some((v) => v.route === route && v.persona === persona);

  it("gives each persona the routes it can reach", () => {
    expect(has("ops.now", "orgAdmin")).toBe(true);
    expect(has("ops.now", "operator")).toBe(true);
    expect(has("ops.now", "admin")).toBe(false);
    expect(has("auth.sign-in", "anonymous")).toBe(true);
    expect(has("auth.sign-in", "orgAdmin")).toBe(false);
    expect(has("ops.now", "anonymous")).toBe(false);
  });
  it("expects the org screen gated for the operator only", () => {
    const gated = (persona: string) =>
      inv.visits.find((v) => v.route === "org.audit" && v.persona === persona)?.expectGated;
    expect(gated("orgAdmin")).toBe(false);
    expect(gated("operator")).toBe(true);
  });
  it("probes platform administration once for a member, and crawls it for the admin", () => {
    expect(has("admin.organizations", "operator")).toBe(true);
    expect(
      inv.visits.find((v) => v.route === "admin.organizations" && v.persona === "operator")
        ?.expectGated,
    ).toBe(true);
    expect(has("admin.runtime", "operator")).toBe(false);
    expect(has("admin.runtime", "admin")).toBe(true);
    expect(
      inv.visits.find((v) => v.route === "admin.runtime" && v.persona === "admin")?.expectGated,
    ).toBe(false);
  });
  it("records what it skipped and why", () => {
    expect(inv.skipped).toContainEqual({
      route: "ops.now",
      persona: "admin",
      reason: "no membership",
    });
  });
  it("ends a redirect on its target", () => {
    const home = inv.visits.find((v) => v.route === "mission.home" && v.persona === "orgAdmin");
    expect(home).toMatchObject({
      kind: "redirect",
      finalRoute: "ops.now",
      path: "/console/reflect-orbital/earendil",
    });
  });
  it("refuses a redirect route it has no target for", () => {
    expect(() => buildInventory([row("x.y", "/x", { redirect: true })], {}, scope)).toThrow(
      /REDIRECTS/,
    );
  });
});

describe("classOf", () => {
  it("follows meta.mode, with the data class from targets.json", () => {
    expect(classOf(row("ops.now", "/x"))).toBe("ops");
    expect(classOf(row("setup.readiness", "/x", { mode: "setup" }))).toBe("setup");
    expect(classOf(row("setup.spacecraft.new", "/x", { mode: "takeover" }))).toBe("ops");
    expect(classOf(row("account", "/x", { mode: "account" }))).toBe("admin");
    expect(classOf(row("ops.timeline", "/x"))).toBe("data");
    expect(classOf(row("ops.spacecraft", "/x"), { tab: "history" })).toBe("data");
    expect(classOf(row("ops.spacecraft", "/x"), { tab: "uplink" })).toBe("ops");
  });
});

describe("applies", () => {
  it("skips a public screen for a signed-in persona", () => {
    expect(
      applies("operator", row("auth.sign-in", "/sign-in", { public: true, mode: null })),
    ).toEqual({
      visit: false,
      skip: "public sign-in screen",
    });
  });
});

describe("gating table", () => {
  it("gates the org screens whose reads are admin-only for a member, not the people list", () => {
    const gated = (name: string) => {
      const verdict = applies("operator", row(name, "/:org/org/x", { mode: "setup" }));
      return verdict.visit && verdict.gated;
    };
    expect(gated("org.audit")).toBe(true);
    expect(gated("org.provider-accounts")).toBe(true);
    expect(gated("org.people")).toBe(false);
    expect(gated("org.settings")).toBe(false);
  });
  it("sends an anonymous visitor of no-org to the sign-in screen", () => {
    const inv = buildInventory(
      [row("auth.no-org", "/no-organization", { mode: null, public: true })],
      {},
      scope,
    );
    expect(inv.visits).toHaveLength(1);
    expect(inv.visits[0]).toMatchObject({
      persona: "anonymous",
      finalRoute: "auth.sign-in",
      kind: "redirect",
    });
  });
  it("leaves out a route whose required parameter is known to be unfillable, and says why", () => {
    const table = [
      row("ops.contact", "/:org/:mission/contacts/:contactId", { mode: null, redirect: true }),
    ];
    const inv = buildInventory(table, {}, scope, undefined, { "ops.contact:contactId": "no pass" });
    expect(inv.visits).toEqual([]);
    expect(inv.skipped.map((s) => s.reason)).toContain("unfillable: no pass");
  });
});
