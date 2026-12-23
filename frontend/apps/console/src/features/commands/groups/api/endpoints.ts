import {
  decoders as d,
  scid as scidReader,
  type Decoded,
  type MissionId,
  type ApiResult,
  request,
} from "@/api/index.ts";
import { MAX_TARGETS } from "../bounds.ts";

/** A route named by an identity NO-GO (DECISIONS #41), so the screen can link to its routing. */
/** commanding.md §POST /command-endpoints: why a target has no uplink endpoint. */
export const endpointFailures = ["no_uplink_route", "multiple_primary_uplink_routes"] as const;

export const endpointFailure = d.nullable(d.knownText(endpointFailures));

export const route = d.object({
  id: d.token,
  name: d.nullable(d.string),
  // free-text: decoded for completeness, never shown or branched on (no vocabulary in the contract)
  direction: d.nullable(d.token),
  profile_id: d.nullable(d.token),
});

/** Compose's endpoint picker (commanding.md §POST /command-endpoints, DECISIONS #41). */
export const targetEndpointsReader = d.object({
  spacecraft_id: d.token,
  resolved_source_endpoint_id: d.nullable(d.token),
  failure: endpointFailure,
  routes: d.cut(route, 100, "Uplink routes"),
  endpoints: d.cut(
    d.object({
      id: d.token,
      name: d.nullable(d.string),
      scid: d.nullable(scidReader),
      managed: d.boolean,
    }),
    50,
    "Source endpoints",
  ),
});

export type TargetEndpoints = Decoded<typeof targetEndpointsReader>;

// bound: a request names at most max_targets, 5000 (apps/cadence_web/lib/cadence_web/console/commanding/command_group_params.ex:27)
const endpointList = d.object({ spacecraft: d.array(targetEndpointsReader, MAX_TARGETS) });

export async function fetchEndpoints(
  missionId: MissionId,
  spacecraftIds: readonly string[],
  signal?: AbortSignal,
): Promise<ApiResult<readonly TargetEndpoints[]>> {
  // #795: the ids go in the body (a fleet's don't fit in a URL); ask for the rows on screen.
  const result = await request(
    `/missions/${encodeURIComponent(missionId)}/command-endpoints`,
    endpointList,
    { method: "POST", body: { spacecraft_ids: spacecraftIds }, ...(signal ? { signal } : {}) },
  );
  return result.ok ? { ok: true, value: result.value.spacecraft } : result;
}
