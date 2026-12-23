import assert from "node:assert/strict";
import { test } from "node:test";
import { cutNoteProblems, cutSites } from "./cut-notes.mjs";

void test("a cut list is found under the key it is read as", () => {
  const sites = cutSites(
    "export const r = object({\n  grants: d.cut(grant, 500, 'Grants'),\n  nested: nullable(cut(x, 5, 'N')),\n});\n",
  );
  assert.deepEqual(
    sites.map((s) => [s.line, s.key, s.exempt]),
    [
      [2, "grants", false],
      [3, "nested", false],
    ],
  );
});

void test("an omitted: comment on the line or the two above exempts a cut", () => {
  const sites = cutSites(
    "// omitted: the panel draws it (Panel.vue:1)\nconst a = object({ events: d.cut(x, 5, 'E') });\n",
  );
  assert.equal(sites[0]?.exempt, true);
});

void test("every cut list in the console has a view that reads its omitted count, or a registered finding", () => {
  const { unregistered, stale } = cutNoteProblems();
  assert.deepEqual(
    unregistered.map((h) => `${h.file}:${h.line} ${h.key}`),
    [],
    "draw OmittedNote / firstOfText / cutTotal where the list is drawn, or bound it on the server and read it strictly",
  );
  assert.deepEqual(stale, [], "these registered lists are read now: remove them from KNOWN");
});
