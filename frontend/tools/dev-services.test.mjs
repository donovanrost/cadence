import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { resolveConfig } from "vite-plus";
import { developmentOrigin, developmentPorts } from "./dev-services.ts";

/**
 * `CONSOLE_VITE_PORT` is the dev slot's own port for the console (`dev/stack env` exports it, and
 * so does a worktree's shell): `developmentOrigin` honors it on purpose. The fixed-port rule is
 * about the table, so the test reads it with the caller's override removed (BUG-R131-1).
 */
/** @param {() => Promise<void>} run */
async function withoutPortOverride(run) {
  const held = process.env.CONSOLE_VITE_PORT;
  delete process.env.CONSOLE_VITE_PORT;
  try {
    await run();
  } finally {
    if (held !== undefined) process.env.CONSOLE_VITE_PORT = held;
  }
}

void test("a slot's CONSOLE_VITE_PORT moves the console's origin and nothing else", async () => {
  await withoutPortOverride(async () => {
    assert.equal(developmentOrigin("console"), "http://127.0.0.1:5181");
    process.env.CONSOLE_VITE_PORT = "11225";
    try {
      assert.equal(developmentOrigin("console"), "http://127.0.0.1:11225");
    } finally {
      delete process.env.CONSOLE_VITE_PORT;
    }
  });
});

void test("every development and preview service uses its unique fixed port", () =>
  withoutPortOverride(checkFixedPorts));

async function checkFixedPorts() {
  const services = Object.keys(developmentPorts);
  assert.equal(new Set(Object.values(developmentPorts)).size, services.length);
  for (const service of services) {
    // These keys come from the frozen configuration, not an external string.
    const name = /** @type {keyof typeof developmentPorts} */ (service);
    const root = new URL(`../apps/${name}/`, import.meta.url);
    const config = await resolveConfig(
      {
        root: root.pathname,
        configFile: new URL("vite.config.ts", root).pathname,
        logLevel: "silent",
      },
      "serve",
    );
    assert.equal(config.server.port, developmentPorts[name], name);
    assert.equal(config.preview.port, developmentPorts[name], name);
    assert.equal(config.server.strictPort, true, name);
    assert.equal(config.preview.strictPort, true, name);
    assert.equal(config.server.origin, developmentOrigin(name), name);
    const manifest = await readFile(new URL("package.json", root), "utf8");
    /** @type {unknown} */
    const pkg = JSON.parse(manifest);
    assert.ok(pkg !== null && typeof pkg === "object" && "scripts" in pkg);
    assert.ok(
      pkg.scripts !== null &&
        typeof pkg.scripts === "object" &&
        "dev" in pkg.scripts &&
        "preview" in pkg.scripts,
    );
    assert.equal(pkg.scripts.dev, "vp dev");
    assert.equal(pkg.scripts.preview, "vp preview");
  }
}
