import type { MissionId } from "@/api/index.ts";
import { request, type ApiResult } from "@/api/index.ts";
import { searchReader, type Search, reserveReader, type SearchInput } from "../singleBookings.ts";

const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/single-bookings`;

export function searchOffers(missionId: MissionId, input: SearchInput): Promise<ApiResult<Search>> {
  return request(`${base(missionId)}/search`, searchReader, {
    method: "POST",
    body: {
      spacecraft_id: input.spacecraftId,
      from: input.from.toISOString(),
      to: input.to.toISOString(),
      direction: input.direction,
      ...(input.routeKeys.length ? { route_keys: input.routeKeys } : {}),
    },
  });
}

export function reserveOffer(missionId: MissionId, token: string, note: string) {
  return request(base(missionId), reserveReader, {
    method: "POST",
    body: { token, ...(note.trim() ? { note: note.trim() } : {}) },
  });
}
