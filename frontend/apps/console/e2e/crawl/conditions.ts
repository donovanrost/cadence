import { execFileSync } from "node:child_process";
import { cpus, loadavg, platform, release } from "node:os";
import type { Targets, Condition } from "./targets.ts";

/**
 * Conditions and the environment block (D1 sections 7 and 11.3): what was scaled, on what machine,
 * and whether it was quiet. Pure helpers plus `snapshot()`, which reads the machine; the measurement
 * protocol (docs/qa/strategy.md) asks for exactly these facts in every report that carries a time.
 */

/** The stack marker `dev/stack up --measure` writes (`var/stack/measure.json`), plus H1's later fields. */
export type StackMarker = Readonly<Record<string, unknown>> | null;

/** `reference` at the 500-spacecraft fleet, `stress` at 1,000 or more (DEC-P1-1 item 2). */
export function conditionOf(
  marker: StackMarker,
  targets: Targets,
  override: Condition | null,
): Condition {
  if (override !== null) return override;
  const count = Number(marker?.["spacecraftCount"] ?? 0);
  const stress = targets.reference?.stress_spacecraft ?? 1000;
  return count >= stress ? "stress" : "reference";
}

/** An aged mission (H1, `dev/stack aged restore`): the marker's history is `aged-<days>d`. */
export const isAged = (marker: StackMarker): boolean => {
  const history = marker?.["history"];
  return typeof history === "string" && history.startsWith("aged");
};

/** True when the document is the production build: module scripts under /console/assets, no dev client. */
export function isProductionDocument(html: string): boolean {
  return (
    /<script type="module"[^>]*src="\/console\/assets\/[^"]+\.js"/.test(html) &&
    !html.includes("/@vite/client") &&
    !html.includes("tidewave")
  );
}

/** Quiet when the 1-minute load is under a quarter of the cores (D1 section 7). */
export const QUIET_LOAD_PER_CPU = 0.25;

export type Quiet = Readonly<{
  quiet: boolean;
  load1: number;
  cpus: number;
  /** Other processes that would disturb a timing (a test run, a build, a browser suite). */
  busy: readonly string[];
}>;

export function quietOf(load1: number, cpuCount: number, busy: readonly string[]): Quiet {
  return {
    quiet: load1 < QUIET_LOAD_PER_CPU * cpuCount && busy.length === 0,
    load1,
    cpus: cpuCount,
    busy,
  };
}

const RUNNER = /mix test|vp build|vite build|playwright test|scripts\/gate|mix compile/;
const SHELLS = new Set(["sh", "bash", "zsh", "dash", "fish", "ksh", "tcsh"]);
/** Under this CPU a process is idle: a shell or a parked runner does not disturb a timing. */
export const BUSY_MIN_CPU = 1;

type PsRow = Readonly<{ pid: number; ppid: number; cpu: number; command: string }>;

const psRows = (psOutput: string): PsRow[] =>
  psOutput.split("\n").flatMap((line) => {
    const m = /^\s*(\d+)\s+(\d+)\s+(\d+(?:\.\d+)?)\s+(.*)$/.exec(line);
    return m === null
      ? []
      : [{ pid: Number(m[1]), ppid: Number(m[2]), cpu: Number(m[3]), command: m[4] ?? "" }];
  });

/** The pid, every ancestor (the shell that started the crawl, the agent above) and every descendant. */
const lineage = (rows: readonly PsRow[], pid: number): Set<number> => {
  const parent = new Map(rows.map((row) => [row.pid, row.ppid]));
  const mine = new Set<number>([pid]);
  // What it started: the crawl's own browsers and workers (not the ancestors' other children).
  for (let grew = true; grew;) {
    grew = false;
    for (const row of rows) {
      if (!mine.has(row.pid) && mine.has(row.ppid)) {
        mine.add(row.pid);
        grew = true;
      }
    }
  }
  const seen = new Set<number>(mine);
  for (let at = parent.get(pid); at !== undefined && at > 1 && !seen.has(at); at = parent.get(at)) {
    seen.add(at);
  }
  return seen;
};

/** The program name of a command line: a shell wrapping `mix test` is not a test run. */
const programOf = (command: string): string =>
  (command.trim().split(/\s+/)[0] ?? "").split("/").pop() ?? "";

/**
 * `ps -axo pid,ppid,pcpu,command` lines of processes a quiet window excludes: real runners (not a
 * shell whose text mentions one), using at least BUSY_MIN_CPU, outside the crawl's own process
 * lineage (`selfPid` and its parents) and not the crawl's own command fragments.
 */
export function busyProcesses(
  psOutput: string,
  own: readonly string[],
  selfPid: number = process.pid,
): string[] {
  const rows = psRows(psOutput);
  const mine = lineage(rows, selfPid);
  return rows
    .filter((row) => RUNNER.test(row.command))
    .filter((row) => !SHELLS.has(programOf(row.command)))
    .filter((row) => row.cpu >= BUSY_MIN_CPU)
    .filter((row) => !mine.has(row.pid))
    .filter((row) => !own.some((fragment) => row.command.includes(fragment)))
    .map((row) => `${row.pid} ${row.cpu.toFixed(1)} ${row.command}`.slice(0, 120));
}

export type Environment = Readonly<{
  cpus: number;
  load1Start: number;
  platform: string;
  osRelease: string;
  node: string;
  quiet: Quiet;
  workers: number;
  viewport: string;
  faro: "off" | "on";
  targets: Readonly<{ file: string; version: number; sha256: string }>;
}>;

/** Reads the machine now. `own` are command-line fragments of the crawl itself (ignored when scanning `ps`). */
export function snapshot(
  own: readonly string[],
): Pick<Environment, "cpus" | "load1Start" | "platform" | "osRelease" | "node" | "quiet"> {
  let ps = "";
  try {
    ps = execFileSync("ps", ["-axo", "pid,ppid,pcpu,command"], { encoding: "utf8" });
  } catch {
    // No ps: the check is then the load alone.
  }
  const load1 = Math.round((loadavg()[0] ?? 0) * 100) / 100;
  return {
    cpus: cpus().length,
    load1Start: load1,
    platform: platform(),
    osRelease: release(),
    node: process.version,
    quiet: quietOf(load1, cpus().length, busyProcesses(ps, own)),
  };
}
