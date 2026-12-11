import { request, type ApiResult } from "@/api";
import { type Decided } from "../decided.ts";
import { reader, templateReader, type SupersededDraft } from "../supersedes.ts";
import type { MissionId } from "@/api/index.ts";

export async function fetchTemplateSupersedes(
  key: Readonly<{ missionId: MissionId; templateId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<Readonly<{ drafts: readonly SupersededDraft[]; decided: Decided | null }>>> {
  const r = await request(
    `/missions/${encodeURIComponent(key.missionId)}/contact-planning/templates/${encodeURIComponent(key.templateId)}/supersedes`,
    templateReader,
    { signal },
  );
  return r.ok
    ? { ok: true, value: { drafts: r.value.drafts, decided: r.value.decided_counts } }
    : r;
}

/** One-off requirements: the drafts a new version, close or cancel supersedes (same row shape). */
export async function fetchRequirementSupersedes(
  key: Readonly<{ missionId: MissionId; requirementId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<readonly SupersededDraft[]>> {
  const r = await request(
    `/missions/${encodeURIComponent(key.missionId)}/contact-planning/requirements/${encodeURIComponent(key.requirementId)}/supersedes`,
    reader,
    { signal },
  );
  return r.ok ? { ok: true, value: r.value.drafts } : r;
}
