/**
 * What a routine or full e2e run covers (DEC-T1-1), decided in one place so the runner script and
 * its test agree. No Playwright imports: `e2e/run.ts` runs this under plain Node.
 */

export const DIAGONAL_A11Y = ["a11y-desktop-admin", "a11y-phone-member"] as const;
export const FULL_A11Y = [
  "a11y-desktop-admin",
  "a11y-desktop-member",
  "a11y-phone-admin",
  "a11y-phone-member",
] as const;

/**
 * A change to any of these can break a role-by-viewport case the diagonal pair does not cover:
 * the a11y specs and their helpers, the shell, the kit and the console's re-export of it.
 */
const A11Y_SENSITIVE: readonly RegExp[] = [
  /(^|\/)apps\/console\/e2e\/a11y\//,
  /(^|\/)apps\/console\/e2e\/support\/(accessibility|keyboard|probe-stop|a11y-[^/]*|screen|dashboards|read-only|sheet)\.ts$/,
  /(^|\/)apps\/console\/playwright\.config\.ts$/,
  /(^|\/)apps\/console\/src\/shell\//,
  /(^|\/)apps\/console\/src\/ui\.ts$/,
  /(^|\/)packages\/apogee-ui\//,
];

/** True when a changed path is one the full a11y matrix must cover. */
export function touchesA11y(file: string): boolean {
  return A11Y_SENSITIVE.some((pattern) => pattern.test(file));
}

export type RunMode = "routine" | "full";
export type A11yChoice = "diagonal" | "full" | "auto";

export type RunPlan = Readonly<{
  mode: RunMode;
  /** Why the a11y set is what it is, for the log. */
  a11yWhy: string;
  /** The projects of the pooled invocation (everything except `scale`). */
  projects: readonly string[];
  /** `scale` runs alone, after, on one worker. */
  scale: Readonly<{ sizes: string; loads: string }>;
}>;

/** `changed` is null when the diff could not be read: then the full matrix runs, never the pair. */
export function planRun(input: {
  mode: RunMode;
  a11y: A11yChoice;
  changed: readonly string[] | null;
}): RunPlan {
  const touched = input.changed === null ? null : input.changed.filter(touchesA11y);
  let full: boolean;
  let a11yWhy: string;
  if (input.a11y === "full") [full, a11yWhy] = [true, "--a11y=full"];
  else if (input.a11y === "diagonal") [full, a11yWhy] = [false, "--a11y=diagonal"];
  else if (input.mode === "full") [full, a11yWhy] = [true, "full run (a milestone)"];
  else if (touched === null) [full, a11yWhy] = [true, "the diff could not be read"];
  else if (touched.length > 0)
    [full, a11yWhy] = [true, `the diff touches a11y: ${touched.slice(0, 3).join(", ")}`];
  else [full, a11yWhy] = [false, "the diff touches no a11y spec, shell or kit file"];
  return {
    mode: input.mode,
    a11yWhy,
    projects: ["desktop", "desktop-serial", ...(full ? FULL_A11Y : DIAGONAL_A11Y)],
    scale:
      input.mode === "full" ? { sizes: "500,1000", loads: "3" } : { sizes: "1000", loads: "3" },
  };
}
