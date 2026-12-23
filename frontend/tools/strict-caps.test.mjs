import assert from "node:assert/strict";
import { test } from "node:test";
import { consoleUnboundedCaps, unboundedCaps } from "./strict-caps.mjs";

void test("a strict cap above 20 with no bound comment is reported", () => {
  const hits = unboundedCaps("const a = d.array(row, 200);\nconst b = array(row);\n");
  assert.deepEqual(
    hits.map((h) => [h.line, h.cap]),
    [
      [1, "200"],
      [2, "default"],
    ],
  );
});

void test("a bound comment on the line above, or two above, clears a cap", () => {
  const text =
    "// bound: page limit 200 (a.ex:1)\nconst a = d.array(row, 200);\n" +
    "// bound: the batch is at most 500 ops (b.ex:2)\nconst b = {\n  ops: d.array(op, 500),\n};\n";
  assert.deepEqual(unboundedCaps(text), []);
});

void test("small literal caps and the degrading readers need no comment", () => {
  const text =
    "const a = d.array(x, 10);\nconst b = d.cut(x, 5000, 'x');\nconst c = d.capped(x, 5000, 'x');\n";
  assert.deepEqual(unboundedCaps(text), []);
});

void test("every strict cap in the console names its bound", () => {
  const hits = consoleUnboundedCaps();
  assert.deepEqual(
    hits.map((h) => `${h.file}:${h.line} (${h.cap})`),
    [],
    "add `// bound: <what bounds it> (<server file:line>)` above the cap, or read the list with cut/capped",
  );
});
