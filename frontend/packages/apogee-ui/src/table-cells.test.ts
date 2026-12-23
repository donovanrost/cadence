import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import ApTable from "./ApTable.vue";

/** QA-2504: a default cell never prints `String(value)` of an object. */
type Row = Readonly<{ id: string; value: unknown }>;
const columns = [{ key: "value", label: "Value" }];

function cell(value: unknown): string {
  const w = mount(ApTable<Row>, {
    props: { columns, rows: [{ id: "r", value }], rowKey: (r: Row) => r.id, caption: "Cells" },
  });
  return w.find("tbody td").text();
}

describe("ApTable default cell", () => {
  it("prints text, finite numbers and booleans, and nothing for no value", () => {
    expect(cell("AOS")).toBe("AOS");
    expect(cell(0)).toBe("0");
    expect(cell(12.5)).toBe("12.5");
    expect(cell(false)).toBe("false");
    expect(cell(null)).toBe("");
    expect(cell(undefined)).toBe("");
  });

  it("says Not known for an object, an array or a number that isn't one", () => {
    expect(cell({ a: 1 })).toBe("Not known");
    expect(cell([1, 2])).toBe("Not known");
    expect(cell(NaN)).toBe("Not known");
    expect(cell(Infinity)).toBe("Not known");
  });
});
