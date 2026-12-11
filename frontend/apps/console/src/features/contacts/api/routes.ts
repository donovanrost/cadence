import type { MissionId } from "@/api/index.ts";
import { request, type ApiResult } from "@/api/index.ts";
import { routesReader, type Routes } from "../routes.ts";

export function fetchRoutes(
  missionId: MissionId,
  spacecraftId: string,
  signal?: AbortSignal,
): Promise<ApiResult<Routes>> {
  return request(
    `/missions/${encodeURIComponent(missionId)}/single-bookings/routes?spacecraft_id=${encodeURIComponent(spacecraftId)}`,
    routesReader,
    signal ? { signal } : {},
  );
}
