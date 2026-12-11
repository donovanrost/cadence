import type { MissionId } from "@/api/index.ts";
import { request, type ApiResult } from "@/api/index.ts";
import { type Pass } from "./passes.ts";
import { type HandStartedContact, passOrContactReader } from "../handStarted.ts";

/** `GET /passes/:id` for any id ?contact= can carry: reservation, scheduled or realized (U78). */
export function fetchPassOrContact(
  missionId: MissionId,
  id: string,
  signal?: AbortSignal,
): Promise<ApiResult<Pass | HandStartedContact>> {
  return request(
    `/missions/${encodeURIComponent(missionId)}/passes/${encodeURIComponent(id)}`,
    passOrContactReader,
    signal ? { signal } : {},
  );
}
