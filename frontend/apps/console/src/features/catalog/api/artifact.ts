import {
  type MissionId,
  decoders as d,
  actor,
  type Decoded,
  type ApiResult,
  request,
} from "@/api/index.ts";
import { importRunRow, catalogPermissions } from "./catalog.ts";

/** The artifact page lists the newest 50 import runs of its file (paging: #217). */
export const artifactRunCap = 50;

/**
 * L18 (api setup.md "Source files", 05aa7e399): one source file, the revisions made from it, its
 * import runs, Import again (K2) and Download (K3).
 */
const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/catalog`;

export const artifactReader = d.object({
  artifact: d.object({
    id: d.token,
    file_name: d.string,
    // Null when the file's format has no registered importer any more.
    format_label: d.nullable(d.string),
    format_version: d.nullable(d.string),
    // free-text: an IANA media type, shown as is.
    media_type: d.nullable(d.string),
    size_bytes: d.nullable(d.integer),
    sha256: d.string,
    uploaded_at: d.timestamp,
    // The artifact stores who uploaded it by name (an email), with no user id (api).
    uploaded_by: d.nullable(actor),
    database: d.object({ id: d.token, name: d.string }),
    download_url: d.string,
  }),
  revisions: d.cut(
    d.object({
      id: d.token,
      number: d.integer,
      label: d.nullable(d.string),
      imported_at: d.timestamp,
    }),
    200,
    "Source file revisions",
  ),
  // bound: Enum.take(runs, 50) (apps/cadence_fleet/lib/cadence/fleet/catalog_overview.ex:106)
  import_runs: d.array(importRunRow, artifactRunCap),
  permissions: catalogPermissions,
});

export type ArtifactPage = Decoded<typeof artifactReader>;

export type ArtifactKey = Readonly<{ missionId: MissionId; artifactId: string }>;

export function fetchArtifact(
  k: ArtifactKey,
  signal: AbortSignal,
): Promise<ApiResult<ArtifactPage>> {
  return request(
    `${base(k.missionId)}/artifacts/${encodeURIComponent(k.artifactId)}`,
    artifactReader,
    {
      signal,
    },
  );
}

/** K2: a new import run on the stored file (202). */
export function reimportArtifact(k: ArtifactKey) {
  return request(
    `${base(k.missionId)}/artifacts/${encodeURIComponent(k.artifactId)}/reimport`,
    d.object({ import_run: d.object({ id: d.token }) }),
    { method: "POST", body: {} },
  );
}
