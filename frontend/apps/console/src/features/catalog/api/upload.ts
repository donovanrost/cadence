import { type Decoded, type MissionId, type ApiResult, request, decoders } from "@/api/index.ts";

const { array, integer, object, string, token } = decoders;

export const importersReader = object({
  // bound: the importers registered in code (apps/cadence_models/lib/cadence/models/catalog.ex:50)
  importers: array(object({ key: token, label: string, extensions: array(string, 20) }), 50),
  max_bytes: integer,
});

export type Importers = Decoded<typeof importersReader>;

const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/catalog`;

export function fetchImporters(
  missionId: MissionId,
  signal: AbortSignal,
): Promise<ApiResult<Importers>> {
  return request(`${base(missionId)}/importers`, importersReader, { signal });
}

export type UploadInput = Readonly<{
  file: File;
  target: Readonly<{ databaseId: string }> | Readonly<{ newName: string }>;
  revisionLabel: string;
  revisionNotes: string;
}>;

export function uploadCatalog(missionId: MissionId, input: UploadInput) {
  const form = new FormData();
  form.append("file", input.file);
  if ("databaseId" in input.target) form.append("database_id", input.target.databaseId);
  else form.append("name", input.target.newName);
  if (input.revisionLabel.trim()) form.append("revision_label", input.revisionLabel.trim());
  if (input.revisionNotes.trim()) form.append("revision_notes", input.revisionNotes.trim());
  return request(`${base(missionId)}/imports`, object({ import_run_id: token }), {
    method: "POST",
    body: form,
  });
}
