import { describe, expect, it } from "vite-plus/test";
import { csvCell, csvText } from "./csv.ts";

describe("csvCell", () => {
  it("quotes commas, quotes and line breaks", () => {
    expect(csvCell("a,b")).toBe('"a,b"');
    expect(csvCell('say "go"')).toBe('"say ""go"""');
    expect(csvCell("a\nb")).toBe('"a\nb"');
    expect(csvCell("a\rb")).toBe('"a\rb"');
  });
  it("leaves plain text, numbers and nothing alone", () => {
    expect(csvCell("plain")).toBe("plain");
    expect(csvCell(12.5)).toBe("12.5");
    expect(csvCell(-3)).toBe("-3");
    expect(csvCell("-3.5e2")).toBe("-3.5e2");
    expect(csvCell(null)).toBe("");
    expect(csvCell(undefined)).toBe("");
  });
  it("defuses text a spreadsheet would run as a formula", () => {
    expect(csvCell("=SUM(A1)")).toBe("'=SUM(A1)");
    expect(csvCell("+1+2")).toBe("'+1+2");
    expect(csvCell("-cmd")).toBe("'-cmd");
    expect(csvCell("@sum")).toBe("'@sum");
    expect(csvCell("=a,b")).toBe(`"'=a,b"`);
  });
});

describe("csvText", () => {
  it("joins rows with the given line break", () => {
    expect(
      csvText([
        ["a", 1],
        ["b", null],
      ]),
    ).toBe("a,1\r\nb,");
    expect(csvText([["a"], ["b"]], "\n")).toBe("a\nb");
  });
});
