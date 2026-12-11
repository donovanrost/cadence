import { decoders as d, detailsOf, isError, type ApiError } from "@/api";
import { failureOutcome } from "@/features/changes/index.ts";
import { formatShort, formatBytes } from "@/ui";
import type { ArtifactPage } from "./api/index.ts";

/** "XTCE 1.2 · 2.4 MB · uploaded 11-12 14:03Z by Mira K." */
export function artifactLine(a: ArtifactPage["artifact"]): string {
  const format =
    a.format_label !== null && a.format_version
      ? `${a.format_label} ${a.format_version}`
      : a.format_label;
  const size = a.size_bytes === null ? null : formatBytes(a.size_bytes);
  const by = a.uploaded_by?.name ? ` by ${a.uploaded_by.name}` : "";
  return [format, size, `uploaded ${formatShort(new Date(a.uploaded_at))}${by}`]
    .filter(Boolean)
    .join(" · ");
}

/** A 409 import_running names the run already on this file, so Import again can open it. */
export function runningRun(error: ApiError): string | null {
  if (!isError(error, "import_running")) return null;
  return detailsOf(error, d.object({ import_run_id: d.token }))?.import_run_id ?? null;
}
export const reimportFailure = (error: ApiError) =>
  isError(error, "import_running")
    ? "An import of this file is already running."
    : failureOutcome(error, "changed").sentence;
