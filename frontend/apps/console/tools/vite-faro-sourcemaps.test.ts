import {
  existsSync,
  mkdirSync,
  readdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterEach, describe, expect, it } from "vite-plus/test";
import { moveMaps, publishedSourceMapsDirectory } from "./vite-faro-sourcemaps.ts";

const roots: string[] = [];
function scratch() {
  const root = mkdtempSync(join(tmpdir(), "faro-maps-"));
  roots.push(root);
  return root;
}

afterEach(() => {
  for (const root of roots.splice(0)) rmSync(root, { recursive: true, force: true });
});

function runBuildEnd(
  options: { release: string; destination: string; published?: string },
  out: string,
) {
  moveMaps(options, out);
}

describe("moveMaps", () => {
  it("moves maps out of the served directory and copies the release to the fixed directory", () => {
    const root = scratch();
    const out = join(root, "out");
    mkdirSync(join(out, "assets"), { recursive: true });
    writeFileSync(join(out, "assets", "x.js"), "code");
    writeFileSync(join(out, "assets", "x.js.map"), "map");
    const destination = join(root, "var");
    const published = join(root, "home", "faro-sourcemaps");

    runBuildEnd({ release: "r1", destination, published }, out);

    expect(existsSync(join(out, "assets", "x.js.map"))).toBe(false);
    expect(existsSync(join(out, "assets", "x.js"))).toBe(true);
    expect(readFileSync(join(destination, "r1", "assets", "x.js.map"), "utf8")).toBe("map");
    expect(readFileSync(join(published, "r1", "assets", "x.js.map"), "utf8")).toBe("map");
  });

  it("keeps only the five newest releases in the fixed directory", () => {
    const root = scratch();
    const published = join(root, "published");
    for (let i = 1; i <= 7; i += 1) {
      const out = join(root, `out${i}`);
      mkdirSync(out, { recursive: true });
      writeFileSync(join(out, `a${i}.js.map`), "m");
      runBuildEnd({ release: `r${i}`, destination: join(root, "var"), published }, out);
    }
    expect(existsSync(join(published, "r7"))).toBe(true);
    expect(readdirSync(published)).toHaveLength(5);
  });
});

describe("publishedSourceMapsDirectory", () => {
  it("defaults to ~/.cache/cadence/faro-sourcemaps and honours the override", () => {
    expect(publishedSourceMapsDirectory({})).toMatch(/\.cache\/cadence\/faro-sourcemaps$/);
    expect(publishedSourceMapsDirectory({ CADENCE_FARO_SOURCEMAPS_DIR: "/srv/maps" })).toBe(
      "/srv/maps",
    );
  });
});
