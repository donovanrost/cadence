import assert from "node:assert/strict";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import { apiCycles, cycleGroups } from "./import-cycles.ts";

const srcRoot = fileURLToPath(new URL("../apps/console/src", import.meta.url));

// A cycle through an api entry can leave a reader undefined at load ("read is not a function").
// Break it by importing the specific module, or by moving the reader into the api file.
void test("no runtime import cycle passes through an api entry", async () => {
  const cycles = await apiCycles(srcRoot);
  assert.deepEqual(
    cycles,
    [],
    `import cycles through api entries:\n${JSON.stringify(cycles, null, 2)}`,
  );
});

void test("cycleGroups finds a two-file cycle and ignores a chain", () => {
  const graph = new Map([
    ["a", ["b"]],
    ["b", ["a", "c"]],
    ["c", []],
  ]);
  assert.deepEqual(
    cycleGroups(graph).map((g) => [...g].sort()),
    [["a", "b"]],
  );
});
