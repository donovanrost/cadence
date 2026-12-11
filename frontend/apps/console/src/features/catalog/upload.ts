import { formatMiB } from "@/ui";
import type { Importers } from "./api/index.ts";

/** Browser-side pre-checks (the server decides): extension and size. */
export function precheck(file: File, importers: Importers): string | null {
  if (file.size > importers.max_bytes)
    return `The file is ${formatMiB(file.size)}; the limit is ${formatMiB(importers.max_bytes)}.`;
  const name = file.name.toLowerCase();
  const known = importers.importers.flatMap((i) => i.extensions.map((e) => e.toLowerCase()));
  if (known.length > 0 && !known.some((ext) => name.endsWith(ext)))
    return `Cadence can't import ${file.name}. Accepted: ${known.join(", ")}.`;
  return null;
}
