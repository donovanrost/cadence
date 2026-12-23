import type { OrganizationId } from "@/api/index.ts";
import { decoders, request, type ApiResult, type Decoded } from "@/api";
import { fleetStates } from "@/features/fleet/index.ts";

/** Contract: docs/apogee/api/setup.md, `GET /organizations/:id/missions` (pass-2 #11). */
const { boolean, cut, integer, nullable, object, oneOf, string, token } = decoders;

const summary = object({
  id: token,
  slug: token,
  name: string,
  spacecraft_count: integer,
  worst_state: nullable(oneOf(fleetStates)),
});
export type MissionSummary = Decoded<typeof summary>;

/** The summaries by mission id, and how many missions past the first 1,000 have none here. */
export type MissionSummaries = Readonly<{
  byId: ReadonlyMap<string, MissionSummary>;
  omitted: number;
}>;

export async function fetchMissionSummaries(
  organizationId: OrganizationId,
  signal: AbortSignal,
): Promise<ApiResult<MissionSummaries>> {
  const result = await request(
    `/organizations/${encodeURIComponent(organizationId)}/missions`,
    // An organization's missions grow with its tenants' work, so the summaries thin past 1,000, never fail.
    object({ missions: cut(summary, 1000, "Mission summaries") }),
    { signal },
  );
  return result.ok
    ? {
        ok: true,
        value: {
          byId: new Map(result.value.missions.map((m) => [m.id, m])),
          omitted: decoders.omittedOf(result.value.missions),
        },
      }
    : result;
}

const org = (organizationId: OrganizationId) =>
  `/organizations/${encodeURIComponent(organizationId)}`;

/** M1 (plans/mission-create.md, api agreed): the form's live slug check. */
const slugCheck = object({ slug: string, available: boolean, suggestion: nullable(string) });
export type MissionSlugCheck = Decoded<typeof slugCheck>;
export function checkMissionSlug(
  key: Readonly<{ organizationId: OrganizationId; slug: string }>,
  signal: AbortSignal,
): Promise<ApiResult<MissionSlugCheck>> {
  return request(
    `${org(key.organizationId)}/missions/slug?slug=${encodeURIComponent(key.slug)}`,
    slugCheck,
    { signal },
  );
}

/** M2: create in this organization. A slug clash is 422 details.slug plus details.suggestion (as AD1). */
const created = object({ mission: object({ id: token, name: string, slug: token }) });
export type CreatedMission = Decoded<typeof created>["mission"];
export async function createMission(
  organizationId: OrganizationId,
  body: Readonly<{ name: string; slug: string }>,
): Promise<ApiResult<CreatedMission>> {
  const r = await request(`${org(organizationId)}/missions`, created, { method: "POST", body });
  return r.ok ? { ok: true, value: r.value.mission } : r;
}
