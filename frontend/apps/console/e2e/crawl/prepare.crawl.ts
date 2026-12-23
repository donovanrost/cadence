import { existsSync, mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname } from "node:path";
import { expect, request, test, type APIRequestContext } from "@playwright/test";
import { BASE_URL, DEMO, PERSONAS, storageStateFor, type PersonaKey } from "../support/env.ts";
import {
  fillAll,
  hasFiller,
  KNOWN_UNFILLABLE,
  rowsAt,
  type Api,
  type FillContext,
} from "./fill.ts";
import { buildInventory, needs } from "./inventory.ts";
import {
  CRAWL_PERSONAS,
  EXPECTED_HOLDS,
  REPRESENTED_BY,
  type CrawlPersona,
  type Holds,
} from "./personas.ts";
import { isAged } from "./conditions.ts";
import {
  ADMIN_MODE_STATE,
  IN_CONTACT_FILE,
  INVENTORY_FILE,
  ROUTES_FILE,
  STACK_MARKER,
} from "./paths.ts";
import { readInContact } from "./in-contact.ts";
import { crawlEnv } from "./config.ts";
import { conditionOf } from "./conditions.ts";
import { CRAWL_KNOWN, forCondition, unknownVisits } from "./known-findings.ts";
import { loadTargets } from "./targets.ts";
import type { RouteRow } from "./route-table.ts";

// crawl-prepare (D2a): reads the route table the unit test dumped, checks the personas against
// their sessions, fills every route parameter over REST and writes e2e/.crawl/inventory.json.
// It fails loudly, once, with every problem listed, before any visit is timed.

type Json = Record<string, unknown>;
const isJson = (value: unknown): value is Json =>
  typeof value === "object" && value !== null && !Array.isArray(value);

async function sessionOf(api: APIRequestContext): Promise<Json> {
  const response = await api.get("/api/v1/session");
  expect(response.status(), "GET /api/v1/session").toBe(200);
  const body: unknown = await response.json();
  if (!isJson(body) || !isJson(body["data"])) throw new Error("GET /session has no data");
  return body["data"];
}

/** What a session holds, read from `GET /session`. */
function holdsOf(session: Json): Holds & { capabilities: string[]; role: string | null } {
  const orgs = Array.isArray(session["organizations"])
    ? session["organizations"].filter(isJson)
    : [];
  const demo = orgs.find((o) => o["id"] === DEMO.organizationId);
  const role = typeof demo?.["role"] === "string" ? demo["role"] : null;
  const caps = Array.isArray(session["capabilities"])
    ? session["capabilities"].map(String).sort()
    : [];
  return {
    signedIn: true,
    member: demo !== undefined,
    organizationAdmin: role === "organization_admin",
    adminMode: session["admin_mode"] === true,
    capabilities: caps,
    role,
  };
}

function readApi(api: APIRequestContext): Api {
  return async (path) => {
    const response = await api.get(`/api/v1${path}`);
    if (response.status() !== 200) throw new Error(`GET ${path} answered ${response.status()}`);
    const body: unknown = await response.json();
    if (!isJson(body) || !("data" in body)) throw new Error(`GET ${path} has no data`);
    return body["data"];
  };
}

// The seed returns once its alarm pass has raised the first alarm, so this wait only covers a stack
// where the alarm is momentarily gone; prepare stays inside its 20 s budget.
const ALARM_WAIT_S = 10;
async function pollForAlarm(read: () => Promise<string | null>): Promise<string | null> {
  let found: string | null = null;
  try {
    await expect
      .poll(async () => (found = await read()), {
        timeout: ALARM_WAIT_S * 1_000,
        intervals: [1_000],
      })
      .not.toBeNull();
  } catch {
    return null;
  }
  return found;
}

test("crawl-prepare: personas, parameters, inventory", async () => {
  const table = JSON.parse(readFileSync(ROUTES_FILE, "utf8")) as RouteRow[];
  const problems: string[] = [];

  // Sessions for the five saved personas (auth.setup.ts), as request contexts.
  const contexts = {} as Record<PersonaKey, APIRequestContext>;
  const holds = {} as Record<PersonaKey, ReturnType<typeof holdsOf>>;
  for (const key of Object.keys(PERSONAS) as PersonaKey[]) {
    contexts[key] = await request.newContext({
      baseURL: BASE_URL,
      storageState: storageStateFor(key),
    });
    holds[key] = holdsOf(await sessionOf(contexts[key]));
  }

  // The environment admin's step-up (admin mode), saved as its own session for the visits.
  if (!holds.admin.adminMode) {
    const session = await sessionOf(contexts.admin);
    const response = await contexts.admin.post("/api/v1/session/admin-mode", {
      headers: { "x-csrf-token": String(session["csrf_token"]), accept: "application/json" },
      data: { password: PERSONAS.admin.password },
    });
    expect(response.status(), "entering admin mode").toBeLessThan(300);
    holds.admin = holdsOf(await sessionOf(contexts.admin));
  }
  mkdirSync(dirname(ADMIN_MODE_STATE), { recursive: true });
  await contexts.admin.storageState({ path: ADMIN_MODE_STATE });

  // Personas: each crawled persona holds what the gating table assumes; the two not crawled equal their stand-in.
  const key = (p: CrawlPersona): PersonaKey => (p === "anonymous" ? "admin" : p);
  for (const persona of CRAWL_PERSONAS) {
    if (persona === "anonymous") continue;
    const expected = EXPECTED_HOLDS[persona];
    const actual = holds[key(persona)];
    for (const name of ["organizationAdmin", "adminMode"] as const)
      if (actual[name] !== expected[name])
        problems.push(
          `persona ${persona}: ${name} is ${String(actual[name])}, the gating table assumes ${String(expected[name])}`,
        );
  }
  for (const [spare, standIn] of Object.entries(REPRESENTED_BY) as [PersonaKey, CrawlPersona][]) {
    const a = holds[spare];
    const b = holds[key(standIn)];
    if (a.role !== b.role || a.capabilities.join() !== b.capabilities.join())
      problems.push(
        `persona ${spare} holds ${String(a.role)}/${a.capabilities.join(",")}, not what ${standIn} holds (${String(b.role)}/${b.capabilities.join(",")}): the crawl does not represent it`,
      );
  }

  // Parameters.
  const adminOrg = holds.orgAdmin.member;
  if (!adminOrg) problems.push(`orgAdmin is not a member of ${DEMO.organizationId}`);
  const mailbox = await request.newContext({ baseURL: BASE_URL });
  // The reference seed books a telemetry pass whose values raise alarms (BUG-R120-1): the crawled
  // spacecraft is the one with an alarm. An aged mission is restored without it, and a stack seeded
  // without it says so with CRAWL_EXPECT_ALARM=0.
  const stackMarker = existsSync(STACK_MARKER)
    ? (JSON.parse(readFileSync(STACK_MARKER, "utf8")) as Record<string, unknown>)
    : {};
  const expectAlarm =
    stackMarker["profile"] === "reference" &&
    !isAged(stackMarker) &&
    process.env["CRAWL_EXPECT_ALARM"] !== "0";
  // `CRAWL_IN_CONTACT=1` (run.sh booked a pass that is still streaming): crawl that craft (QA-12501).
  const inContact = process.env["CRAWL_IN_CONTACT"] === "1" ? readInContact(IN_CONTACT_FILE) : null;
  const context: FillContext = {
    ...(inContact ? { inContact: { spacecraftId: inContact.spacecraft_id } } : {}),
    ...(expectAlarm ? { expectAlarm: { seconds: ALARM_WAIT_S, poll: pollForAlarm } } : {}),
    api: readApi(contexts.orgAdmin),
    adminApi: readApi(contexts.admin),
    organizationId: DEMO.organizationId,
    missionId: DEMO.missionId,
    invitationToken: async () => {
      const response = await mailbox.get("/dev/mailbox/json");
      if (response.status() !== 200)
        throw new Error(`GET /dev/mailbox/json answered ${response.status()}`);
      const body = (await response.json()) as { data?: Json[] };
      for (const mail of body.data ?? []) {
        const to = Array.isArray(mail["to"]) ? mail["to"].map(String) : [];
        const token = /\/console\/invitations\/(\S+)/.exec(String(mail["text_body"]))?.[1];
        if (to.includes("qa-console-pending@example.invalid") && token) return token;
      }
      throw new Error(
        "no invitation mail to qa-console-pending@example.invalid in the dev mailbox",
      );
    },
  };
  const wanted = needs(table, hasFiller);
  const fill = await fillAll(context, wanted);
  for (const f of fill.unfillable) problems.push(`unfillable parameter ${f.key}: ${f.reason}`);
  // A registered unfillable that now fills is stale. An aged mission has rows the fresh seed lacks, so
  // such an entry's value is used there, and strict (a failure) only on a stack that is not aged.
  const markerText = existsSync(STACK_MARKER) ? readFileSync(STACK_MARKER, "utf8") : "{}";
  const aged = isAged(JSON.parse(markerText) as Record<string, unknown>);
  const filled: Record<string, string> = { ...fill.filled };
  for (const key of fill.stale) {
    if (aged) filled[key] = fill.staleValues[key] ?? "";
    else problems.push(`${key} now fills: remove it from KNOWN_UNFILLABLE (strict, shrink-only)`);
  }

  const scope = { org: DEMO.organizationSlug, mission: DEMO.missionSlug };
  const inventory = buildInventory(
    table,
    filled,
    scope,
    CRAWL_PERSONAS,
    Object.fromEntries(Object.entries(KNOWN_UNFILLABLE).filter(([k]) => !(k in filled))),
  );

  // D2b: what the "what was scaled" claim rests on. The fleet the server really has must be the
  // count the stack says it was seeded with, and the spacecraft ids the requests are checked against.
  const marker = existsSync(STACK_MARKER)
    ? (JSON.parse(readFileSync(STACK_MARKER, "utf8")) as Json)
    : null;
  const spacecraft = rowsAt(
    await readApi(contexts.orgAdmin)(`/missions/${DEMO.missionId}/fleet/layout`),
    "rows",
    "fleet layout",
  );
  const expectedCount = Number(marker?.["spacecraftCount"] ?? DEMO.spacecraftCount);
  if (spacecraft.length !== expectedCount)
    problems.push(
      `GET /fleet/layout lists ${spacecraft.length} spacecraft, the stack says ${expectedCount}: "what was scaled" would be wrong`,
    );
  const loaded = loadTargets();
  const condition = conditionOf(marker, loaded.targets, crawlEnv(process.env).condition);
  for (const entry of unknownVisits(forCondition(CRAWL_KNOWN, aged), inventory.visits))
    problems.push(
      `known finding ${entry.finding} names ${entry.persona} ${entry.visit}, which is not in the inventory: remove it`,
    );

  mkdirSync(dirname(INVENTORY_FILE), { recursive: true });
  writeFileSync(
    INVENTORY_FILE,
    `${JSON.stringify(
      {
        generatedAt: new Date().toISOString(),
        scope,
        routes: table.length,
        personas: Object.fromEntries(
          (Object.keys(holds) as PersonaKey[]).map((k) => [
            k,
            {
              role: holds[k].role,
              capabilities: holds[k].capabilities,
              adminMode: holds[k].adminMode,
            },
          ]),
        ),
        condition,
        fleet: {
          ids: spacecraft.map((r) => String(r["id"])),
          scids: spacecraft.map((r) => String(r["scid"])),
        },
        parameters: filled,
        unfillable: fill.known,
        visits: inventory.visits,
        skipped: inventory.skipped,
      },
      null,
      2,
    )}\n`,
  );
  console.log(
    `[crawl-prepare] ${table.length} routes, ${inventory.visits.length} visits, ${inventory.skipped.length} skipped, ${Object.keys(filled).length} parameters filled, ${fill.known.length} known unfillable`,
  );
  for (const c of Object.values(contexts)) await c.dispose();
  await mailbox.dispose();
  expect(problems, "crawl-prepare problems (every one listed)").toEqual([]);
});
