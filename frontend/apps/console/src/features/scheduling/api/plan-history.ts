import { request, type ApiResult, type MissionId } from "@/api";
import { planHistoryReader, type PlanHistory } from "../plan-history.ts";

export function fetchPlanHistory(
  missionId: MissionId,
  planId: string,
  signal?: AbortSignal,
): Promise<ApiResult<PlanHistory>> {
  return request(
    `/missions/${encodeURIComponent(missionId)}/contact-plans/${encodeURIComponent(planId)}/history`,
    planHistoryReader,
    signal ? { signal } : {},
  );
}
