import type { Page } from "@playwright/test";
import { DEMO } from "./env.ts";
import { isJson, type Json } from "./scale-fleet.ts";

/**
 * Serves the fleet's reads from one fleet `data` (R50c): `GET /fleet` as worst-first pages,
 * `GET /fleet/layout` and the push's layout rows. The fleet is the real one, degraded or scaled by a
 * spec; this file only shapes it the way the server does since R50a.
 */

function rowsOf(data: Json): Json[] {
  const rows = data["spacecraft"];
  if (!Array.isArray(rows)) throw new Error("fleet fixture: data.spacecraft is not an array");
  return rows.filter(isJson);
}

const RANK: Readonly<Record<string, number>> = {
  critical: 0,
  caution: 1,
  stale: 2,
  never_heard: 3,
  nominal: 4,
};

/**
 * The whole real fleet as one `data` object (envelope and every row): the fixture walks the
 * server's worst-first pages itself (R50a), the way the console no longer does, so a spec can
 * degrade or scale a fleet and serve it back as pages and a layout.
 */
export async function readWholeFleet(page: Page): Promise<Json> {
  const rows: Json[] = [];
  let envelope: Json = {};
  let cursor: string | null = null;
  for (let pages = 0; pages < 200; pages += 1) {
    const query: string = `limit=200${cursor === null ? "" : `&cursor=${encodeURIComponent(cursor)}`}`;
    const response = await page.request.get(`/api/v1/missions/${DEMO.missionId}/fleet?${query}`);
    const body: unknown = await response.json();
    if (!isJson(body) || !isJson(body["data"])) throw new Error("fleet fixture: unexpected body");
    const { spacecraft: _page, matched: _matched, ...rest } = body["data"];
    envelope = rest;
    rows.push(...rowsOf(body["data"]));
    const meta = isJson(body["meta"]) ? body["meta"] : {};
    cursor = typeof meta["next_cursor"] === "string" ? meta["next_cursor"] : null;
    if (cursor === null) break;
  }
  return { ...envelope, spacecraft: rows };
}

/** A `GET /fleet` answer for a whole fleet `data`: its filters, worst-first order and cursor. */
export function fleetPageFrom(data: Json, url: URL): Json {
  const want = (key: string) => url.searchParams.get(key);
  const states = want("state")?.split(",");
  const ids = want("ids")?.split(",");
  const text = want("q")?.toLowerCase();
  const kept = rowsOf(data)
    .filter(
      (row) =>
        (states === undefined || states.includes(String(row["state"]))) &&
        (want("plane") === null || String(row["plane"]) === want("plane")) &&
        (ids === undefined || ids.includes(String(row["id"]))) &&
        (want("contact") === null || row["in_contact"] === true) &&
        (text === undefined ||
          String(row["name"]).toLowerCase().includes(text) ||
          String(row["scid"]).startsWith(text)),
    )
    .sort(
      (a, b) =>
        (RANK[String(a["state"])] ?? 9) - (RANK[String(b["state"])] ?? 9) ||
        Number(b["violating_points"] ?? 0) - Number(a["violating_points"] ?? 0) ||
        Number(a["scid"]) - Number(b["scid"]),
    );
  const from = Number(want("cursor") ?? "0");
  const limit = Number(want("limit") ?? "50");
  const { spacecraft: _all, ...envelope } = data;
  const count = (state: string) => kept.filter((row) => row["state"] === state).length;
  const planes = [
    ...new Set(
      rowsOf(data).flatMap((row) => (typeof row["plane"] === "number" ? [row["plane"]] : [])),
    ),
  ].sort((a, b) => a - b);
  return {
    data: {
      ...envelope,
      planes,
      matched: kept.length,
      // The counts of the rows the filter keeps (R66), as the server sends them.
      matched_counts: {
        total: kept.length,
        critical: count("critical"),
        caution: count("caution"),
        stale: count("stale"),
        nominal: count("nominal"),
        never_heard: count("never_heard"),
        fresh: kept.filter((row) => row["last_received_at"] !== null && row["stale"] !== true)
          .length,
        in_contact: kept.some((row) => row["in_contact"] !== null)
          ? kept.filter((row) => row["in_contact"] === true).length
          : null,
      },
      spacecraft: kept.slice(from, from + limit),
    },
    meta: { next_cursor: from + limit < kept.length ? String(from + limit) : null },
  };
}

/** The compact row of every spacecraft: `GET /fleet/layout` and the push's `layout`. */
export function layoutRowsOf(data: Json): Json[] {
  return rowsOf(data).map((row) => {
    const profile = isJson(row["profile"]) ? row["profile"] : null;
    const worst = isJson(row["worst_point"]) ? row["worst_point"] : null;
    return {
      id: row["id"],
      scid: row["scid"],
      name: row["name"],
      plane: row["plane"],
      slot: row["slot"],
      phase_deg: row["phase_deg"],
      state: row["state"],
      in_contact: row["in_contact"],
      // R66: what the matrix dims by (profile) and what its hover says (last heard, worst point).
      profile_id: profile === null ? null : profile["id"],
      last_received_at: row["last_received_at"] ?? null,
      worst_point:
        worst === null
          ? null
          : {
              point_name: worst["point_name"],
              source: worst["source"],
              evaluated_at: worst["evaluated_at"] ?? null,
            },
    };
  });
}

/** A `fleet` push for a whole fleet `data`: the envelope and layout rows, no row bodies (R50a). */
export function fleetPushFrom(push: Json, data: Json): Json {
  const { spacecraft: _rows, ...envelope } = data;
  return { ...push, ...envelope, layout: layoutRowsOf(data) };
}

/** Serves `GET /fleet` (as pages) and `GET /fleet/layout` from one fleet `data`. */
export async function routeFleetReads(page: Page, fleet: () => Promise<Json>): Promise<void> {
  const path = `/api/v1/missions/${DEMO.missionId}/fleet`;
  await page.route(
    (url) => url.pathname === path,
    async (route) => {
      const data = await fleet().catch(ignoreDisposal);
      if (data)
        await route
          .fulfill({ json: fleetPageFrom(data, new URL(route.request().url())) })
          .catch(() => undefined);
    },
  );
  await page.route(
    (url) => url.pathname === `${path}/layout`,
    async (route) => {
      const data = await fleet().catch(ignoreDisposal);
      if (data)
        await route
          .fulfill({
            json: { data: { observed_at: data["observed_at"], rows: layoutRowsOf(data) } },
          })
          .catch(() => undefined);
    },
  );
}

/** A read cut short by the test ending (context or page disposed) is `null`; anything else is the test's to see. */
export function ignoreDisposal(error: unknown): null {
  if (error instanceof Error && /disposed|closed|Target page/i.test(error.message)) return null;
  throw error;
}
