import type { Page } from "@playwright/test";
import { costOf, endpointOf, type ApiCall, type Recorder } from "../support/requests.ts";
import type { ApiEntry } from "./marks.ts";

/**
 * Requests of a load (D1 section 5.4): Resource Timing entries become `ApiCall`s so the repo's own
 * `costOf` gives count, serial depth and chain unchanged; the crawler adds bytes, the slowest
 * request with its ids, the server share of the chain and the per-spacecraft fan-out signals.
 */

/** Distinct spacecraft named in a screen's requests at or above this count is a fan-out (UI rule 7). */
export const FANOUT_SPACECRAFT = 5;

export type SlowRequest = Readonly<{
  endpoint: string;
  ms: number;
  ttfbMs: number;
  status: number;
  wireBytes: number;
  requestId: string | null;
  /** The 32-hex trace id of the request's `traceparent`; null while Faro (which adds it) is off. */
  traceId: string | null;
  /** `queries=N; db_ms=..; wall_ms=..` from `x-cadence-db`. */
  db: string | null;
}>;

export type RequestSummary = Readonly<{
  count: number;
  wireBytes: number;
  decodedBytes: number;
  serialDepth: number;
  chain: readonly string[];
  /** Sum along the chain of each request's server time (`wall_ms`, else time to first byte). */
  serverChainMs: number | null;
  joins: number;
  repeated: readonly Readonly<{ endpoint: string; count: number }>[];
  distinctSpacecraft: number;
  /** `/fleet` reads outside the allowed forms (`fleetReadsOf`), path and query, in arrival order. */
  fleetReads: readonly string[];
  slowest: SlowRequest | null;
  assetCount: number;
  assetWireBytes: number;
}>;

/** What the response and request headers said, per request, in arrival order per URL. */
export type Headers = Readonly<{
  requestId: string | null;
  traceparent: string | null;
  db: string | null;
}>;

/** Collects `/api/v1` headers from the Playwright side; joined to Resource Timing by URL and order. */
export type HeaderLog = Readonly<{ byName: ReadonlyMap<string, readonly Headers[]> }>;

export function watchHeaders(page: Page): HeaderLog {
  const byName = new Map<string, Headers[]>();
  page.on("response", (response) => {
    const url = new URL(response.url());
    if (!url.pathname.startsWith("/api/v1/")) return;
    const head = response.headers();
    const sent = response.request().headers();
    const list = byName.get(url.pathname + url.search) ?? [];
    list.push({
      requestId: head["x-request-id"] ?? null,
      traceparent: sent["traceparent"] ?? head["traceparent"] ?? null,
      db: head["x-cadence-db"] ?? null,
    });
    byName.set(url.pathname + url.search, list);
  });
  return { byName };
}

/** `wall_ms=41.0` from the dev header, or null. */
export function wallMsOf(db: string | null): number | null {
  const match = /wall_ms=([\d.]+)/.exec(db ?? "");
  return match?.[1] === undefined ? null : Number(match[1]);
}

/** The trace id of a W3C `traceparent` (`00-<32 hex>-<16 hex>-<flags>`), or null. */
export function traceIdOf(traceparent: string | null): string | null {
  return /^00-([0-9a-f]{32})-[0-9a-f]{16}-[0-9a-f]{2}$/.exec(traceparent ?? "")?.[1] ?? null;
}

/** The fleet's identities: ids (`spacecraft-earendil-001`) and SCIDs (small numbers, read in context only). */
export type FleetIdentity = Readonly<{ ids: ReadonlySet<string>; scids: ReadonlySet<string> }>;

/** Path words and query keys after which a bare number is a SCID (`/fleet/312`, `?scid=312`). */
const SCID_AFTER = new Set(["fleet", "spacecraft", "scid", "scids", "sc_id", "spacecraft_id"]);

/**
 * Distinct spacecraft the requests name: any path segment or query value (comma separated too)
 * that is a spacecraft id, and a SCID where it follows a word that says so. A bare `limit=3` is not
 * spacecraft 3. Catches loops that differ in a query, not a path.
 */
export function distinctSpacecraft(urls: readonly string[], fleet: FleetIdentity): number {
  const found = new Set<string>();
  const see = (token: string, after: string | null) => {
    if (token === "") return;
    if (fleet.ids.has(token)) found.add(token);
    else if (after !== null && SCID_AFTER.has(after) && fleet.scids.has(token))
      found.add(`scid:${token}`);
  };
  for (const url of urls) {
    const parsed = new URL(url, "http://x");
    const segments = parsed.pathname.split("/");
    segments.forEach((segment, i) => see(segment, segments[i - 1] ?? null));
    for (const [key, value] of parsed.searchParams)
      for (const token of value.split(",")) see(token, key);
  }
  return found.size;
}

/**
 * The `/fleet` reads a screen made beyond what R50 allows (DEC-R50c-1, QA-5003): the whole-fleet
 * page and `/fleet/layout` belong to Fleet and Now. Allowed anywhere: a bounded read by `ids=`, a
 * plane page (`plane=`, or `plane_of=<spacecraft>`, R120), the envelope (`limit=1`), `/fleet/spacecraft/:ref` and `/fleet/ids`.
 */
export function fleetReadsOf(names: readonly string[]): string[] {
  const found: string[] = [];
  for (const name of names) {
    const url = new URL(name, "http://x");
    const match = /^\/api\/v1\/missions\/[^/]+\/fleet(\/.*)?$/.exec(url.pathname);
    if (match === null) continue;
    const sub = match[1] ?? "";
    if (sub === "/ids" || sub.startsWith("/spacecraft/")) continue;
    const q = url.searchParams;
    if (
      sub === "" &&
      (q.has("ids") || q.has("plane") || q.has("plane_of") || q.get("limit") === "1")
    )
      continue;
    found.push(url.pathname.replace(/^\/api\/v1\/missions\/[^/]+/, "") + url.search);
  }
  return found;
}

const stubRecorder = (calls: ApiCall[], joins: number): Recorder => ({
  calls,
  joins: Array.from({ length: joins }, (_, i) => ({ topic: `join-${i}`, at: 0 })),
  join: () => undefined,
  settle: () => Promise.resolve(),
});

export function summarise(
  entries: readonly ApiEntry[],
  headers: HeaderLog,
  windowEnd: number,
  joins: number,
  assets: Readonly<{ count: number; wireBytes: number }>,
  fleet: FleetIdentity,
): RequestSummary {
  const calls: ApiCall[] = entries.map((e) => ({
    method: "GET",
    url: e.name,
    endpoint: endpointOf(e.name),
    start: e.start,
    end: e.responseEnd,
    bytes: e.wireBytes,
    status: e.status,
  }));
  const cost = costOf(stubRecorder(calls, joins), windowEnd);
  const headerOf = (e: ApiEntry): Headers | null =>
    headers.byName.get(e.name)?.[e.occurrence] ?? null;
  let slowest: ApiEntry | null = null;
  for (const e of entries)
    if (slowest === null || e.responseEnd - e.start > slowest.responseEnd - slowest.start)
      slowest = e;
  const head = slowest === null ? null : headerOf(slowest);
  // The server time along the chain: the entries `costOf` named, by endpoint, latest of each.
  const chainEntries = cost.chain.map((label) =>
    [...entries].reverse().find((e) => `GET ${endpointOf(e.name)}` === label),
  );
  const serverMs = chainEntries.map((e) =>
    e === undefined ? null : (wallMsOf(headerOf(e)?.db ?? null) ?? e.responseStart - e.start),
  );
  return {
    count: cost.requests,
    wireBytes: entries.reduce((n, e) => n + e.wireBytes, 0),
    decodedBytes: entries.reduce((n, e) => n + e.decodedBytes, 0),
    serialDepth: cost.serialDepth,
    chain: cost.chain,
    serverChainMs:
      serverMs.length === 0 || serverMs.includes(null)
        ? null
        : serverMs.reduce<number>((a, b) => a + (b ?? 0), 0),
    joins: cost.joins,
    repeated: cost.repeated,
    distinctSpacecraft: distinctSpacecraft(
      entries.map((e) => e.name),
      fleet,
    ),
    fleetReads: fleetReadsOf(entries.map((e) => e.name)),
    slowest:
      slowest === null
        ? null
        : {
            endpoint: endpointOf(slowest.name),
            ms: slowest.responseEnd - slowest.start,
            ttfbMs: slowest.responseStart - slowest.start,
            status: slowest.status,
            wireBytes: slowest.wireBytes,
            requestId: head?.requestId ?? null,
            traceId: traceIdOf(head?.traceparent ?? null),
            db: head?.db ?? null,
          },
    assetCount: assets.count,
    assetWireBytes: assets.wireBytes,
  };
}

/**
 * Whether a screen fans out per spacecraft: one endpoint read with 5 or more different URLs, or 5
 * or more distinct spacecraft named where the screen is not one spacecraft's own page. The own
 * pages name one craft (two while a request is mid-flight), so there the threshold is the same 5.
 */
export function fanoutOf(summary: RequestSummary): string[] {
  const found = summary.repeated.map((r) => `${r.endpoint} x${r.count}`);
  if (summary.distinctSpacecraft >= FANOUT_SPACECRAFT)
    found.push(`${summary.distinctSpacecraft} distinct spacecraft in request URLs`);
  return found;
}
