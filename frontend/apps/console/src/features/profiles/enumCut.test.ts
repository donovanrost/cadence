import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api";
import SchemaForm from "@/features/changes/SchemaForm.vue";
import type { KindSchema } from "@/features/changes/api/index.ts";
import { field } from "./api.ts";
import { schemaFieldOf } from "./sectionEdit.ts";

// QA-2416 (R133): a profile field's choices (catalog revisions among them) are cut at 200 and the
// server sends them all; the form says "first 200 of 203 choices" under the select.
const choice = (i: number) => ({ value: `rev${i}`, label: `Revision ${i}` });
const formOf = (n: number) => {
  const r = decode(field, {
    path: "catalog_revision_id",
    label: "Catalog revision",
    type: "reference",
    unit: null,
    enum: Array.from({ length: n }, (_, i) => choice(i)),
    range: null,
    default: null,
    overridable: true,
    runtime_impact: "none",
    help: null,
    value: null,
    overridden_by: 0,
  });
  if (!r.ok) throw r.error;
  const schema: KindSchema = { kind: "spacecraft_profile", fields: [schemaFieldOf(r.value)] };
  return mount(SchemaForm, { props: { schema, errors: {}, modelValue: {} } });
};

describe("a profile field with more choices than the read lists", () => {
  it("says the first 200 of 203 choices", () => {
    expect(formOf(203).text()).toContain("First 200 of 203 choices.");
  });

  it("says nothing for a whole list", () => {
    expect(formOf(3).text()).not.toContain("choices.");
  });
});
