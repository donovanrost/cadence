import { request, type ApiResult, type Decoded, type MissionId } from "@/api";
import { planDaysReader } from "../day-strip.ts";

export function fetchPlanDays(
  missionId: MissionId,
  from: string,
  to: string,
  signal?: AbortSignal,
): Promise<ApiResult<Decoded<typeof planDaysReader>>> {
  return request(
    `/missions/${encodeURIComponent(missionId)}/contact-plans/days?from=${from}&to=${to}`,
    planDaysReader,
    signal ? { signal } : {},
  );
}
