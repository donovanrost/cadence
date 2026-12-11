import { request, type ApiResult, decoders as d, decoders } from "@/api";
import {
  templateSchemaReader,
  type TemplateSchema,
  type Target,
  previewReader,
} from "../templates.ts";
import { templateStates } from "./summary.ts";
import { type TemplateVerb } from "../lifecycle.ts";
import type { MissionId } from "@/api/index.ts";

const { integer, object, token } = decoders;

const base = (missionId: MissionId) =>
  `/missions/${encodeURIComponent(missionId)}/contact-planning/templates`;

export function fetchTemplateSchema(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<TemplateSchema>> {
  return request(`${base(missionId)}/schema`, templateSchemaReader, { signal });
}

export function previewTemplate(
  missionId: MissionId,
  body: Readonly<{ target: Target; document: unknown; days?: number }>,
  signal: AbortSignal,
) {
  return request(`${base(missionId)}/preview`, previewReader, { method: "POST", body, signal });
}

export function saveTemplate(
  missionId: MissionId,
  id: string | null,
  body: Readonly<{
    name: string;
    target: Target;
    document: unknown;
    expected_version?: number;
    /** Creates only: one per form open, reused on retry (api 66875fb39). */
    operation_id?: string;
  }>,
) {
  return request(
    id ? `${base(missionId)}/${encodeURIComponent(id)}` : base(missionId),
    object({ id: token, version: integer }),
    {
      method: "POST",
      body,
    },
  );
}

export function transitionTemplate(
  missionId: MissionId,
  templateId: string,
  verb: TemplateVerb,
  body: Readonly<{ expected_version: number; reason: string }>,
) {
  return request(
    `/missions/${encodeURIComponent(missionId)}/contact-planning/templates/${encodeURIComponent(templateId)}/${verb}`,
    d.object({ id: d.token, state: d.known(templateStates), version: d.integer }),
    { method: "POST", body },
  );
}
