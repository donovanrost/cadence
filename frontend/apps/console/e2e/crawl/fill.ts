import type { Need } from "./inventory.ts";

/**
 * Parameter filling over REST (D1 section 2.3): for each route parameter the crawl cannot do
 * without, the endpoint that lists its entity and the field that names the first one. A filler that
 * finds nothing throws `Unfillable` with the reason; `fillAll` collects every one so the prepare
 * step fails once, listing all of them, before any visit.
 */

/** GET under `/api/v1`, answering the response's `data`. */
export type Api = (path: string) => Promise<unknown>;

export type FillContext = Readonly<{
  /** The organization admin's reads. */
  api: Api;
  /** The environment admin's reads (admin mode), for `/admin/*`. */
  adminApi: Api;
  organizationId: string;
  missionId: string;
  /** Reads the one-time token of the open invitation from the dev mailbox. */
  invitationToken: () => Promise<string>;
  /**
   * Set when the seed booked the alarm pass (`EARENDIL_SEED_ALARM_FIXTURE`, BUG-R120-1): the crawled
   * spacecraft is then the one with an active alarm, and the filler waits for the first alarm, at
   * most `seconds` (`poll` repeats the read until it answers or the time is up, then answers null),
   * and fails when none comes. Unset, the crawled spacecraft is the first of the fleet.
   */
  /**
   * `CRAWL_IN_CONTACT=1` (QA-12501): run.sh booked a pass that is still streaming, and this is its
   * spacecraft (an id). The crawled spacecraft is that one, whatever alarms other crafts have.
   */
  inContact?: Readonly<{ spacecraftId: string }>;
  expectAlarm?: Readonly<{
    seconds: number;
    poll: (read: () => Promise<string | null>) => Promise<string | null>;
  }>;
}>;

export class Unfillable extends Error {}

type Row = Readonly<Record<string, unknown>>;

const isRow = (value: unknown): value is Row =>
  typeof value === "object" && value !== null && !Array.isArray(value);

/** The array at `path` (dot-separated keys) of `data`; `data` itself when it is an array and `path` is empty. */
export function rowsAt(data: unknown, path: string, what: string): Row[] {
  let at: unknown = data;
  for (const key of path === "" ? [] : path.split(".")) {
    if (!isRow(at) || !(key in at))
      throw new Unfillable(`${what}: the response has no \`${path}\``);
    at = at[key];
  }
  if (!Array.isArray(at)) throw new Unfillable(`${what}: \`${path || "data"}\` is not a list`);
  return at.filter(isRow);
}

/** The text of `field` of `row`; numbers are accepted (revisions, SCIDs). */
export function field(row: Row | undefined, name: string, what: string): string {
  const value = row?.[name];
  if (typeof value === "string" && value !== "") return value;
  if (typeof value === "number") return String(value);
  throw new Unfillable(
    row === undefined ? `${what}: the list is empty` : `${what}: the first row has no \`${name}\``,
  );
}

/** The first row of `list` (optionally the first for which `where` holds), its `name` field. */
export async function first(
  get: Api,
  path: string,
  list: string,
  what: string,
  options: Readonly<{ name?: string; where?: (row: Row) => boolean }> = {},
): Promise<string> {
  const rows = rowsAt(await get(path), list, what);
  const row = options.where ? rows.find(options.where) : rows[0];
  if (row === undefined)
    throw new Unfillable(`${what}: no ${options.where ? "matching row" : "row"} in ${path}`);
  return field(row, options.name ?? "id", what);
}

const mission = (c: FillContext, rest: string) => `/missions/${c.missionId}/${rest}`;
const org = (c: FillContext, rest: string) => `/organizations/${c.organizationId}/${rest}`;

type Filler = (c: FillContext) => Promise<string>;

/** The SCID of the spacecraft with this id, from the fleet layout. */
async function scidOf(c: FillContext, id: string): Promise<string> {
  const fleet = rowsAt(await c.api(mission(c, "fleet/layout")), "rows", "fleet layout");
  return field(
    fleet.find((row) => row["id"] === id),
    "scid",
    `fleet layout row of ${id}`,
  );
}

/**
 * The SCID of the spacecraft with an active alarm. The simulator streams telemetry only during a
 * booked pass, so the alarm appears a little after the seed: `wait.poll` repeats the read, bounded,
 * and the failure says what the seed was meant to do.
 */
async function alarmedScid(c: FillContext, wait: NonNullable<FillContext["expectAlarm"]>) {
  const read = async (): Promise<string | null> => {
    const alarms = rowsAt(await c.api(mission(c, "alarms?limit=1")), "alarms", "alarms");
    const id = alarms[0]?.["spacecraft_id"];
    return typeof id === "string" ? scidOf(c, id) : null;
  };
  const scid = await wait.poll(read);
  if (scid === null)
    throw new Unfillable(
      `no alarm on any spacecraft within ${Math.round(wait.seconds)} s: the seed's alarm pass ` +
        `(EARENDIL_SEED_ALARM_FIXTURE=1, dev/seed/earendil_alarm_fixture.exs) did not stream telemetry that raised one; ` +
        `check GET /passes for the booked pass and the simulator log, or set CRAWL_EXPECT_ALARM=0 on a stack seeded without it`,
    );
  return scid;
}

/** The dashboard `dev/seed/console_coverage.exs` shares and snapshots, and the playlist it lists. */
export const SEEDED_DASHBOARD = "dashboard-earendil-overview";

const SEEDED = {
  widget: "QA Battery Charge",
  service: "QA Console Service",
  invitee: "qa-console-pending@example.invalid",
} as const;

const named = (name: string, value: string) => (row: Row) => row[name] === value;

/** The revision numbers of the newest `count` entries of the configuration history, newest first. */
async function newestRevisions(c: FillContext, count: number): Promise<string[]> {
  const rows = rowsAt(await c.api(mission(c, "config/revisions")), "revisions", "config revisions");
  const numbers = rows
    .map((r) => field(r, "revision", "config revisions"))
    .sort((a, b) => Number(b) - Number(a));
  if (numbers.length < count)
    throw new Unfillable(
      `config revisions: ${numbers.length} revision(s), the route needs ${count}`,
    );
  return numbers.slice(0, count);
}

/** The settings of the seeded dashboard: its shares and snapshots. */
async function sharedView(c: FillContext, kind: "shares" | "snapshots"): Promise<string> {
  const settings = await c.api(mission(c, `dashboards/${SEEDED_DASHBOARD}/settings`));
  return field(
    rowsAt(settings, `${kind}.rows`, `${SEEDED_DASHBOARD} ${kind}`)[0],
    "id",
    `${SEEDED_DASHBOARD} ${kind}`,
  );
}

/** `route:param` to its filler. Every parameter the router has needs one, or a reason in `UNFILLED_OPTIONAL`. */
export const FILLERS: Readonly<Record<string, Filler>> = {
  // Mission screens: fleet, spacecraft, profiles.
  "ops.spacecraft:scId": (c) =>
    c.inContact
      ? scidOf(c, c.inContact.spacecraftId)
      : c.expectAlarm
        ? alarmedScid(c, c.expectAlarm)
        : first(c.api, mission(c, "fleet?limit=1"), "spacecraft", "fleet", { name: "scid" }),
  "setup.spacecraft.one:spacecraftId": (c) =>
    first(c.api, mission(c, "spacecraft?limit=1"), "spacecraft", "spacecraft"),
  "setup.spacecraft.configuration:spacecraftId": (c) =>
    first(c.api, mission(c, "spacecraft?limit=1"), "spacecraft", "spacecraft"),
  "setup.profile:profileId": (c) => first(c.api, mission(c, "profiles"), "profiles", "profiles"),
  // Commanding and contacts.
  "ops.commands.request:requestId": (c) =>
    first(c.api, mission(c, "command-groups"), "groups", "command groups"),
  // Six days back and one ahead: the fresh seed books one pass ahead, an aged mission's passes end at
  // the build's history end (MS3: the default window held none and prepare failed on the aged crawl).
  "ops.contact:contactId": (c) => {
    const day = 86_400_000;
    const from = new Date(Date.now() - 6 * day).toISOString().slice(0, 19) + "Z";
    const to = new Date(Date.now() + day).toISOString().slice(0, 19) + "Z";
    return first(c.api, mission(c, `passes?from=${from}&to=${to}&limit=1`), "passes", "passes");
  },
  // Ground network and comms.
  "ops.contacts.replan.station:stationId": (c) =>
    first(c.api, mission(c, "ground-stations"), "stations", "ground stations"),
  "setup.stations:stationId": (c) =>
    first(c.api, mission(c, "ground-stations"), "stations", "ground stations"),
  "setup.stations.providers:providerId": (c) =>
    first(c.api, mission(c, "providers"), "providers", "providers"),
  "setup.comms.transports:transportId": (c) =>
    first(c.api, mission(c, "transports"), "transports", "transports"),
  "setup.data-sources:sourceId": (c) =>
    first(c.api, mission(c, "data-sources"), "sources", "data sources"),
  // Dashboards.
  "ops.dashboard:dashboardId": (c) =>
    first(c.api, mission(c, "dashboards?limit=1"), "dashboards", "dashboards"),
  "ops.dashboard.settings:dashboardId": (c) =>
    first(c.api, mission(c, "dashboards?limit=1"), "dashboards", "dashboards"),
  "ops.dashboards.library.item:itemId": (c) =>
    first(c.api, mission(c, "dashboard-library"), "items", "dashboard library", {
      where: named("name", SEEDED.widget),
    }),
  "ops.dashboards.present:playlistId": (c) =>
    first(c.api, mission(c, "dashboard-playlists"), "playlists", "dashboard playlists"),
  "ops.dashboards.share:shareId": (c) => sharedView(c, "shares"),
  "ops.dashboards.snapshot:snapshotId": (c) => sharedView(c, "snapshots"),
  // Catalog and configuration history.
  "setup.catalog.artifact:artifactId": async (c) => {
    const revision = rowsAt(
      await c.api(mission(c, "catalog")),
      "database.revisions",
      "catalog revisions",
    )[0];
    const artifact = revision?.["artifact"];
    return field(
      typeof artifact === "object" && artifact !== null ? (artifact as Row) : undefined,
      "id",
      "catalog artifact",
    );
  },
  "setup.catalog.model:revisionId": async (c) => {
    const revision = rowsAt(
      await c.api(mission(c, "catalog")),
      "database.revisions",
      "catalog revisions",
    )[0];
    const model = revision?.["model"];
    return field(
      typeof model === "object" && model !== null ? (model as Row) : undefined,
      "revision_id",
      "catalog model revision",
    );
  },
  "setup.catalog.import:importId": (c) =>
    first(c.api, mission(c, "catalog"), "database.import_runs", "catalog import runs"),
  "setup.catalog.database:databaseId": (c) =>
    first(c.api, mission(c, "catalog"), "databases", "catalog databases"),
  // An activation request is `decided` once the seed's second administrator approved it.
  "setup.activation:requestId": async (c) => {
    for (const state of ["decided", "pending"]) {
      const rows = rowsAt(
        await c.api(mission(c, `activations?state=${state}`)),
        "requests",
        "activation requests",
      );
      if (rows[0] !== undefined) return field(rows[0], "id", "activation requests");
    }
    throw new Unfillable("activation requests: none pending or decided");
  },
  "setup.revision:revision": async (c) => (await newestRevisions(c, 1))[0] ?? "",
  "setup.revisions.compare:from": async (c) => (await newestRevisions(c, 2))[1] ?? "",
  "setup.revisions.compare:to": async (c) => (await newestRevisions(c, 2))[0] ?? "",
  // Contact planning.
  "setup.contact-planning.requirement:requirementId": (c) =>
    first(
      c.api,
      mission(c, "contact-planning/requirements"),
      "requirements",
      "contact requirements",
    ),
  "setup.contact-planning.template:templateId": (c) =>
    first(c.api, mission(c, "contact-planning/templates"), "templates", "contact-rule templates"),
  // Organization.
  "org.people.person:userId": (c) =>
    first(c.api, org(c, "people"), "members", "organization members", { name: "user_id" }),
  "org.people.service:serviceId": (c) =>
    first(c.api, org(c, "service-identities"), "service_identities", "service identities", {
      where: named("name", SEEDED.service),
    }),
  "org.people.invitation:invitationId": (c) =>
    first(c.api, org(c, "people"), "invitations", "invitations", {
      where: (r) => r["email"] === SEEDED.invitee && r["status"] === "pending",
    }),
  "org.provider-accounts:accountId": (c) =>
    first(c.api, org(c, "provider-accounts"), "accounts", "provider accounts"),
  // Platform admin and public.
  "admin.organization:orgId": (c) =>
    first(c.adminApi, "/admin/organizations", "organizations", "platform organizations"),
  "auth.invitation:token": (c) => c.invitationToken(),
};

/**
 * Parameters nothing in the current seed can fill, each with the cause. A visit that needs one is
 * left out of the inventory and the report names it. Strict (DEC-ORCH-4): when the filler starts to
 * succeed the prepare step fails until the entry is removed, so this list can only shrink.
 */
export const KNOWN_UNFILLABLE: Readonly<Record<string, string>> = {};

export type Fill = Readonly<{
  filled: Readonly<Record<string, string>>;
  /** Parameters that failed to fill and are not registered: the prepare step fails on these. */
  unfillable: readonly { key: string; reason: string }[];
  /** Registered in KNOWN_UNFILLABLE and still failing: reported, not failed. */
  known: readonly { key: string; reason: string }[];
  /** Registered in KNOWN_UNFILLABLE but now filled: the entry is stale and must go. */
  stale: readonly string[];
  /** What the stale entries filled with: an aged mission has the rows the fresh seed lacks. */
  staleValues: Readonly<Record<string, string>>;
}>;

export const hasFiller = (key: string): boolean => key in FILLERS;

/** Fills every need in parallel; a failure is recorded with its reason, never thrown singly. */
export async function fillAll(context: FillContext, needs: readonly Need[]): Promise<Fill> {
  const settled = await Promise.all(
    needs.map(async (need) => {
      const key = `${need.route}:${need.param.name}`;
      const filler = FILLERS[key];
      if (filler === undefined) return { key, error: "no filler registered" };
      try {
        return { key, value: await filler(context) };
      } catch (error) {
        return { key, error: error instanceof Error ? error.message : String(error) };
      }
    }),
  );
  const filled: Record<string, string> = {};
  const unfillable: { key: string; reason: string }[] = [];
  const known: { key: string; reason: string }[] = [];
  const stale: string[] = [];
  const staleValues: Record<string, string> = {};
  for (const s of settled) {
    const registered = KNOWN_UNFILLABLE[s.key];
    if ("value" in s && s.value !== undefined) {
      if (registered !== undefined) {
        stale.push(s.key);
        staleValues[s.key] = s.value;
      } else filled[s.key] = s.value;
    } else if (registered !== undefined)
      known.push({ key: s.key, reason: `${registered} (${s.error ?? "unknown"})` });
    else unfillable.push({ key: s.key, reason: s.error ?? "unknown" });
  }
  return { filled, unfillable, known, stale, staleValues };
}

export { mission, org };
