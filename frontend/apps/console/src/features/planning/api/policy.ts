import { decoders, request, type ApiResult } from "@/api";
import { policyVersionStates, policyReader, type Policy } from "../policy.ts";
import type { MissionId } from "@/api/index.ts";

const { integer, object } = decoders;

const base = (missionId: MissionId) =>
  `/missions/${encodeURIComponent(missionId)}/contact-planning/policy`;

export function fetchPolicy(missionId: MissionId, signal: AbortSignal): Promise<ApiResult<Policy>> {
  return request(base(missionId), policyReader, { signal });
}

export function savePolicy(
  missionId: MissionId,
  body: Readonly<{ document: unknown; expected_version: number | null; reason: string }>,
) {
  // A first save has no version to expect; an empty reason means none (api 7e454da56).
  const payload = {
    document: body.document,
    ...(body.expected_version === null ? {} : { expected_version: body.expected_version }),
    ...(body.reason === "" ? {} : { reason: body.reason }),
  };
  return request(
    base(missionId),
    object({ version: integer, state: decoders.known(policyVersionStates) }),
    {
      method: "POST",
      body: payload,
    },
  );
}

export function decidePolicy(
  missionId: MissionId,
  version: number,
  body: Readonly<{ decision: "approve" | "reject"; comment: string }>,
) {
  return request(
    `${base(missionId)}/${version}/decision`,
    object({ version: integer, state: decoders.known(policyVersionStates) }),
    { method: "POST", body },
  );
}
