import { developmentServer, developmentPreview } from "../../tools/dev-services.ts";
import tailwindcss from "@tailwindcss/vite";
import vue from "@vitejs/plugin-vue";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";
import { defineConfig, lazyPlugins } from "vite-plus";
import { moveSourceMaps, publishedSourceMapsDirectory } from "./tools/vite-faro-sourcemaps.ts";

// Phoenix serves /console/* and stays the browser origin in development; it loads
// modules from this server cross-origin (see ARCHITECTURE.md "Serving").
const phoenixOutput = fileURLToPath(
  new URL("../../../apps/cadence_web/priv/static/console", import.meta.url),
);

const sourceMaps = process.env["CADENCE_CONSOLE_SOURCEMAP"] === "1";
const faroSourceMaps = fileURLToPath(new URL("../../../var/faro-sourcemaps", import.meta.url));

// `<git short sha>-<UTC build time>`: the source-map directory and Faro's app.release.
function buildRelease() {
  let sha = "nogit";
  try {
    sha = execFileSync("git", ["rev-parse", "--short", "HEAD"], { encoding: "utf8" }).trim();
  } catch {
    // Built outside a checkout: the time alone still makes the release unique.
  }
  const stamp = new Date().toISOString().replaceAll(/[-:]/g, "").slice(0, 15);
  return `${sha}-${stamp}`;
}
const release = buildRelease();

export default defineConfig({
  base: "/console/",
  resolve: {
    alias: [{ find: "@", replacement: fileURLToPath(new URL("./src", import.meta.url)) }],
  },
  server: { ...developmentServer("console"), cors: true },
  preview: developmentPreview("console"),
  define: { __CADENCE_RELEASE__: JSON.stringify(release) },
  // Hidden maps (CADENCE_CONSOLE_SOURCEMAP=1) have no sourceMappingURL comment and are moved out of
  // the served directory by the plugin below; default builds emit none.
  build: {
    outDir: phoenixOutput,
    emptyOutDir: true,
    target: "es2022",
    sourcemap: sourceMaps ? "hidden" : false,
  },
  // e2e/support: the in-page probes the browser specs run (#189).
  test: {
    environment: "happy-dom",
    include: [
      "src/**/*.test.ts",
      "e2e/support/*.test.ts",
      "e2e/crawl/*.test.ts",
      "tools/*.test.ts",
    ],
  },
  plugins:
    lazyPlugins(() => [
      tailwindcss(),
      vue(),
      ...(sourceMaps
        ? [
            moveSourceMaps({
              release,
              destination: faroSourceMaps,
              published: publishedSourceMapsDirectory(),
            }),
          ]
        : []),
    ]) ?? [],
});
