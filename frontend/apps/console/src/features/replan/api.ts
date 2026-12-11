import { request, type ApiResult } from "@/api";
import {
  availabilityReader,
  impactReader,
  type StationAvailability,
  type StationImpact,
} from "./station.ts";
import type { MissionId } from "@/api/index.ts";

const base = (missionId: MissionId, stationId: string) =>
  `/missions/${encodeURIComponent(missionId)}/station-availability/${encodeURIComponent(stationId)}`;

export function fetchAvailability(
  key: Readonly<{ missionId: MissionId; stationId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<StationAvailability>> {
  return request(base(key.missionId, key.stationId), availabilityReader, { signal });
}

export function fetchStationImpact(
  key: Readonly<{ missionId: MissionId; stationId: string; from: string; to: string }>,
  signal: AbortSignal,
): Promise<ApiResult<StationImpact>> {
  const q = new URLSearchParams({ from: key.from, to: key.to });
  return request(`${base(key.missionId, key.stationId)}/impact?${q.toString()}`, impactReader, {
    signal,
  });
}
