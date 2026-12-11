import type { RolloutTarget } from "./rollout.ts";
import type { ImportRunDetail } from "./api/index.ts";
export type Diagnostic = ImportRunDetail["diagnostics"][number];

/** C3's target for a run's revision, or null when it has no revision or no composition to pin. */
export function rolloutTarget(run: ImportRunDetail): RolloutTarget | null {
  const r = run.revision;
  return r && r.composition_id
    ? { id: r.id, number: r.number, compositionId: r.composition_id }
    : null;
}

export function severityCounts(diagnostics: readonly Diagnostic[]) {
  return {
    error: diagnostics.filter((d) => d.severity === "error").length,
    warning: diagnostics.filter((d) => d.severity === "warning").length,
    info: diagnostics.filter((d) => d.severity === "info").length,
  };
}

export type DiagnosticGroup = Readonly<{
  key: string;
  severity: Diagnostic["severity"];
  code: string;
  message: string;
  count: number;
  paths: readonly string[];
}>;

/** Identical diagnostics collapse into one line with a count (errors first, then warnings, info). */
export function groupDiagnostics(diagnostics: readonly Diagnostic[]): readonly DiagnosticGroup[] {
  const groups = new Map<
    string,
    {
      severity: Diagnostic["severity"];
      code: string;
      message: string;
      count: number;
      paths: string[];
    }
  >();
  for (const d of diagnostics) {
    const key = `${d.severity}|${d.code}|${d.message}`;
    const group = groups.get(key) ?? {
      severity: d.severity,
      code: d.code,
      message: d.message,
      count: 0,
      paths: [],
    };
    group.count += 1;
    if (d.path !== null && group.paths.length < 3) group.paths.push(d.path);
    groups.set(key, group);
  }
  const rank = { error: 0, warning: 1, info: 2 } as const;
  return [...groups.entries()]
    .map(([key, g]) => ({ key, ...g }))
    .sort((a, b) => rank[a.severity] - rank[b.severity] || b.count - a.count);
}

/** Catalog.md C1 strip: "212→218" with "+7 ~4 −1" (zero parts dropped; "no changes" when none). */
export function kindTile(
  c: Readonly<{ before: number; after: number; added: number; changed: number; removed: number }>,
): Readonly<{ value: string; caption: string }> {
  const parts = [
    c.added > 0 ? `+${c.added}` : null,
    c.changed > 0 ? `~${c.changed}` : null,
    c.removed > 0 ? `−${c.removed}` : null,
  ].filter(Boolean);
  return {
    value: c.before === c.after ? String(c.after) : `${c.before}→${c.after}`,
    caption: parts.length > 0 ? parts.join(" ") : "no changes",
  };
}

/** C1 Diff's meta: "Against rev 14 · sorted by risk" (U17: a catalog revision is "rev N", never "rN"). */
export const diffMeta = (baseNumber: number | null): string =>
  baseNumber === null ? "Sorted by risk" : `Against rev ${baseNumber} · sorted by risk`;
