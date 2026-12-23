import { decoders, request, type ApiResult } from "@/api";
import {
  listReader,
  type RequirementPage,
  requirementSchemaReader,
  type RequirementSchema,
  detailReader,
  type RequirementDetail,
  type RequirementQuery,
  type EndAction,
  byTemplateReader,
  type TemplateDayCounts,
} from "../requirements.ts";
import type { MissionId } from "@/api/index.ts";

const { integer, object, token } = decoders;

const base = (missionId: MissionId) =>
  `/missions/${encodeURIComponent(missionId)}/contact-planning/requirements`;

export function fetchRequirementSchema(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<RequirementSchema>> {
  return request(`${base(missionId)}/schema`, requirementSchemaReader, { signal });
}

export function fetchRequirements(
  q: RequirementQuery,
  signal: AbortSignal,
): Promise<ApiResult<RequirementPage>> {
  const params = new URLSearchParams({ limit: "50" });
  if (q.after) params.set("after", q.after);
  if (q.source) params.set("source", q.source);
  return request(`${base(q.missionId)}?${params.toString()}`, listReader, { signal });
}

export function fetchRequirement(
  key: Readonly<{ missionId: MissionId; requirementId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<RequirementDetail>> {
  return request(`${base(key.missionId)}/${encodeURIComponent(key.requirementId)}`, detailReader, {
    signal,
  });
}

/** Create (id null) or a new version: an omitted key carries over, explicit null clears. */
export function saveRequirement(
  missionId: MissionId,
  id: string | null,
  body: Readonly<{
    content: Record<string, unknown>;
    expected_version?: number;
    /** Creates only: one per form open, reused on retry (api 66875fb39, qa P4). */
    operation_id?: string;
  }>,
) {
  return request(
    id ? `${base(missionId)}/${encodeURIComponent(id)}` : base(missionId),
    object({ id: token, version: integer }),
    { method: "POST", body },
  );
}

/** Close (the need is over) or cancel (withdrawn): final, with a required reason. */
export function endRequirement(
  missionId: MissionId,
  id: string,
  action: EndAction,
  body: Readonly<{ expected_version: number; reason: string }>,
) {
  return request(
    `${base(missionId)}/${encodeURIComponent(id)}/${action}`,
    object({ id: token, state: decoders.known(["closed", "canceled"] as const), version: integer }),
    { method: "POST", body },
  );
}

/** P4 "From templates" (api df98dcd3): per template, the requirements whose window opens that UTC day. */
export function fetchByTemplate(
  key: Readonly<{ missionId: MissionId; day: string }>,
  signal: AbortSignal,
): Promise<ApiResult<TemplateDayCounts>> {
  return request(
    `${base(key.missionId)}/by-template?day=${encodeURIComponent(key.day)}`,
    byTemplateReader,
    {
      signal,
    },
  );
}
