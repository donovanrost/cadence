/**
 * The skip guard (qa T1 design 6.5): a skip reads as a pass and takes no time, so a silent one
 * hides lost coverage (E2 found six phone dashboards tests that had skipped this way). Every skip
 * states why: `test.skip(condition, "reason")`, or `test.skip(true, "reason")`.
 */
export type SkipAnnotation = Readonly<{ type: string; description?: string | undefined }>;

/** What is wrong with a skipped test's annotations, or null when it states a reason. */
export function skipProblem(annotations: readonly SkipAnnotation[]): string | null {
  const skips = annotations.filter((a) => a.type === "skip" || a.type === "fixme");
  if (skips.length === 0)
    return "no skip annotation (skipped by a project filter or an unconditional test.skip())";
  const stated = skips.some((a) => (a.description ?? "").trim().length >= 8);
  return stated ? null : "the skip has no reason of at least 8 characters";
}
