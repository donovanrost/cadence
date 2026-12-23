import { cpSync, mkdirSync, readdirSync, renameSync, rmSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join, relative } from "node:path";
import type { Plugin } from "vite";

/**
 * Hidden source maps stay out of what Phoenix serves and packages. With
 * `CADENCE_CONSOLE_SOURCEMAP=1` Vite writes `*.map` files without a `sourceMappingURL` comment (no
 * browser ever asks for one); this plugin moves them, keeping their relative paths, into
 * `<repo>/var/faro-sourcemaps/<release>/`, the directory the shared Alloy mounts read-only. Its
 * `faro.receiver` maps a frame `https://console.cadence.invalid/console/assets/x.js` to
 * `<release>/assets/x.js.map`. The five newest release directories are kept.
 *
 * The shared Alloy cannot see a worktree, so the release directory is also copied to a fixed host path
 * outside every checkout, `~/.cache/cadence/faro-sourcemaps` (`CADENCE_FARO_SOURCEMAPS_DIR` overrides;
 * the same variable sets docker-compose's mount). DEC-F3-1.
 */

/** The fixed host directory the shared Alloy mounts; see docker-compose.yml. */
export function publishedSourceMapsDirectory(
  environment: Record<string, string | undefined> = process.env,
): string {
  return (
    environment["CADENCE_FARO_SOURCEMAPS_DIR"] ||
    join(homedir(), ".cache", "cadence", "faro-sourcemaps")
  );
}

const KEEP_RELEASES = 5;

function mapFiles(directory: string): string[] {
  return readdirSync(directory, { withFileTypes: true }).flatMap((entry) => {
    const path = join(directory, entry.name);
    if (entry.isDirectory()) return mapFiles(path);
    return entry.name.endsWith(".map") ? [path] : [];
  });
}

function pruneReleases(root: string, current: string) {
  const releases = readdirSync(root, { withFileTypes: true })
    .filter((entry) => entry.isDirectory())
    .map((entry) => ({ name: entry.name, at: statSync(join(root, entry.name)).mtimeMs }))
    .sort((a, b) => b.at - a.at);
  for (const old of releases.slice(KEEP_RELEASES)) {
    if (old.name !== current) rmSync(join(root, old.name), { recursive: true, force: true });
  }
}

type MoveOptions = { release: string; destination: string; published?: string };

/** Moves the `*.map` files of one build out of `outDir`, then copies the release to the fixed directory. */
export function moveMaps(options: MoveOptions, outDir: string) {
  const target = join(options.destination, options.release);
  for (const file of mapFiles(outDir)) {
    const to = join(target, relative(outDir, file));
    mkdirSync(dirname(to), { recursive: true });
    renameSync(file, to);
  }
  pruneReleases(options.destination, options.release);
  if (options.published) {
    mkdirSync(options.published, { recursive: true });
    cpSync(target, join(options.published, options.release), { recursive: true });
    pruneReleases(options.published, options.release);
  }
}

export function moveSourceMaps(options: MoveOptions): Plugin {
  return {
    name: "cadence-move-source-maps",
    apply: "build",
    writeBundle(output) {
      if (output.dir) moveMaps(options, output.dir);
    },
  };
}
