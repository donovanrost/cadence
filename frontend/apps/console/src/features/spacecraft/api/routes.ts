import {
  decoders,
  jsonObject,
  type Decoded,
  type MissionId,
  type SpacecraftId,
  type ApiResult,
  request,
} from "@/api/index.ts";

const extraRouteReader = decoders.object({
  id: decoders.token,
  // Field values are read through the kind schema's paths.
  document: jsonObject,
});

export type ExtraRoute = Decoded<typeof extraRouteReader>;

/** U79 (api B): one extra route's stored document, for KindEditor's Edit. */
export function fetchExtraRoute(
  key: Readonly<{ missionId: MissionId; spacecraftId: SpacecraftId; routeId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<ExtraRoute>> {
  const m = encodeURIComponent(key.missionId);
  const sc = encodeURIComponent(key.spacecraftId);
  return request(
    `/missions/${m}/spacecraft/${sc}/routes/${encodeURIComponent(key.routeId)}`,
    extraRouteReader,
    { signal },
  );
}
