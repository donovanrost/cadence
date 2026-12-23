import {
  type Reader,
  decoders,
  type Decoded,
  type MissionId,
  type ApiResult,
  request,
} from "@/api/index.ts";
import { catalogPermissions } from "./catalog.ts";

const { array, boolean, integer, nullable, object, oneOf, optional, string, timestamp, token } =
  decoders;

const count: Reader<number> = (value, path = "") => {
  const n = integer(value, path);
  if (n < 0) throw new decoders.DecodeError(path, "non-negative integer");
  return n;
};

const kindCounts = object({
  before: count,
  after: count,
  added: count,
  changed: count,
  removed: count,
});

const diff = object({
  summary: object({
    commands: nullable(kindCounts),
    telemetry: nullable(kindCounts),
    unchanged: count,
    total_before: count,
    breaking: nullable(count),
  }),
  // bound: @max_changes 500 (apps/cadence_models/lib/cadence/models/catalog_diff.ex:29,97)
  changes: array(
    object({
      op: oneOf(["added", "changed", "removed"]),
      kind: oneOf(["command", "telemetry", "other"]),
      name: string,
      /** The first change, e.g. `arguments/duration/type: size_in_bits 8 → 16`; null when added/removed. */
      change: nullable(string),
      breaking: boolean,
    }),
    20000,
  ),
  /** api cab661fe: at most 500 changes, breaking first; true when more exist. */
  truncated: optional(boolean),
});

export const importRunReader = object({
  id: token,
  status: oneOf(["running", "succeeded", "failed"]),
  started_at: timestamp,
  completed_at: nullable(timestamp),
  file: object({
    name: string,
    format_label: string,
    size_bytes: nullable(count),
    /** L18 (api 05aa7e399): the stored file; null when it's gone. */
    artifact: optional(nullable(object({ id: token, download_url: string }))),
  }),
  // free-text: the importer's sentence for why the run failed.
  failure_reason: nullable(string),
  declaration_count: nullable(count),
  diagnostics: decoders.cut(
    object({
      severity: oneOf(["error", "warning", "info"]),
      // free-text: importer diagnostic codes, an open vocabulary per importer, shown mono.
      code: token,
      message: string,
      path: nullable(string),
    }),
    20000,
    "Import diagnostics",
  ),
  revision: nullable(
    object({
      id: token,
      number: count,
      label: nullable(string),
      /** D3 (#544): the revision's one-layer composition, what C3 pins. */
      composition_id: nullable(token),
    }),
  ),
  base_revision: nullable(object({ id: token, number: count })),
  diff: nullable(diff),
  /** #1160: Replace file (a new import) is the upload's check. */
  permissions: catalogPermissions,
});

export type ImportRunDetail = Decoded<typeof importRunReader>;

export function fetchImportRun(
  key: Readonly<{ missionId: MissionId; importId: string }>,
  signal: AbortSignal,
): Promise<ApiResult<ImportRunDetail>> {
  return request(
    `/missions/${encodeURIComponent(key.missionId)}/catalog/imports/${encodeURIComponent(key.importId)}`,
    importRunReader,
    { signal },
  );
}
