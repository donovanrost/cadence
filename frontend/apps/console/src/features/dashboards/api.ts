import type { DashboardId } from "@/api/index.ts";
import type { MissionId } from "@/api/index.ts";
import {
  DecodeError,
  decoders as d,
  request,
  requestPage,
  scid as scidReader,
  spacecraftId as spacecraftIdReader,
  type ApiResult,
  type Decoded,
  type Reader,
  dashboardId as dashboardIdReader,
} from "@/api";
import type { SpacecraftSearchPage } from "@/features/fleet/index.ts";
import { workspaceSnapshot } from "./model/snapshot.ts";

/**
 * Dashboards endpoints (plans/dashboards.md, "D5 proposed shape"). Base
 * `/api/v1/missions/:m/dashboards`. Invalidation: `dashboards` (document) plus
 * `telemetry`, `limits`, `alarms`, `events` (data).
 */

const dashboardHead = d.object({
  id: dashboardIdReader,
  name: d.string,
  description: d.nullable(d.string),
  // bound: a dashboard has at most 32 tags (apps/cadence_web/lib/cadence_web/console/workspace/dashboard_settings.ex:18,243)
  tags: d.array(d.string, 64),
  current_version: d.nullable(d.integer),
  updated_at: d.nullable(d.timestamp),
});

const viewShape = d.object({
  dashboard: dashboardHead,
  can_edit: d.boolean,
  /**
   * The first page of the mission's spacecraft by name, plus the selected one (the server never sends
   * the fleet). The picker that searches the rest is the scope search read (QA-2316, R50c).
   */
  // bound: first page of 10 plus the selected one (apps/cadence_workspace/lib/cadence/workspace/dashboards/dashboard_page.ex:24,109)
  scope_options: d.array(
    d.object({ id: d.token, name: d.string, scid: d.nullable(d.integer) }),
    11,
  ),
  /** null: never made current, and the viewer isn't an author. */
  snapshot: d.nullable(workspaceSnapshot),
  resolved_at: d.timestamp,
});

/** The view is for the dashboard and mission asked for; a snapshot of anything else is refused. */
function viewFor(
  missionId: MissionId,
  dashboardId: DashboardId,
): Reader<Decoded<typeof viewShape>> {
  return (value, path = "") => {
    const view = viewShape(value, path);
    if (view.dashboard.id !== dashboardId)
      throw new DecodeError(`${path}.dashboard.id`, dashboardId);
    const s = view.snapshot;
    if (s && (s.dashboard_id !== dashboardId || s.mission_id !== missionId))
      throw new DecodeError(`${path}.snapshot`, `dashboard ${dashboardId} of mission ${missionId}`);
    return view;
  };
}

export type DashboardView = Decoded<typeof viewShape>;

/** The viewer's runtime, as URL query text (`now-6h`/`now` or ISO bounds; empty = defaults). */
export type Runtime = Readonly<{ from: string; to: string; spacecraftId: string }>;

export function fetchDashboard(
  missionId: MissionId,
  dashboardId: DashboardId,
  runtime: Runtime,
  signal?: AbortSignal,
): Promise<ApiResult<DashboardView>> {
  const params = new URLSearchParams();
  if (runtime.from && runtime.to) {
    params.set("from", runtime.from);
    params.set("to", runtime.to);
  }
  if (runtime.spacecraftId) params.set("spacecraft_id", runtime.spacecraftId);
  const query = params.toString();
  const path = `/missions/${encodeURIComponent(missionId)}/dashboards/${encodeURIComponent(dashboardId)}`;
  return request(
    query ? `${path}?${query}` : path,
    viewFor(missionId, dashboardId),
    signal ? { signal } : {},
  );
}

const scopeSearch = d.object({
  // bound: search `limit` 1..50 (apps/cadence_fleet/lib/cadence/fleet/directory.ex:132,192)
  spacecraft: d.array(d.object({ id: spacecraftIdReader, name: d.string, scid: scidReader }), 50),
  matched: d.integer,
});

/**
 * `GET /dashboards/scope-spacecraft?q&limit&cursor` (QA-2316, DEC-TRIAGE-1 ruling 5): the active
 * spacecraft a dashboard can be scoped to, searched, 20 a page; `matched` counts every match.
 * Shaped like `fetchSpacecraftSearch` so the same picker reads it.
 */
export async function fetchScopeSpacecraft(
  missionId: MissionId,
  query: string,
  signal?: AbortSignal,
  cursor?: string,
): Promise<ApiResult<SpacecraftSearchPage>> {
  const params = new URLSearchParams({ q: query, limit: "20" });
  if (cursor !== undefined) params.set("cursor", cursor);
  const path = `/missions/${encodeURIComponent(missionId)}/dashboards/scope-spacecraft`;
  const page = await requestPage(
    `${path}?${params.toString()}`,
    scopeSearch,
    signal ? { signal } : {},
  );
  if (!page.ok) return page;
  const { value, nextCursor } = page.value;
  return {
    ok: true,
    value: {
      rows: value.spacecraft.map(({ id, name, scid }) => ({ id, name, scid })),
      matched: value.matched,
      next: nextCursor,
    },
  };
}
