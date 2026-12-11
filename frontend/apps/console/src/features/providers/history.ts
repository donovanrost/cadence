import type { AccountVersions } from "./api.ts";

export type AccountVersion = AccountVersions["versions"][number];

/** A changed value as text; credentials arrive as their reference only (never a secret). */
export function valueText(v: unknown): string {
  if (v === null) return "—";
  if (typeof v === "string") return v === "" ? "(empty)" : v;
  if (typeof v === "number" || typeof v === "boolean") return String(v);
  return JSON.stringify(v);
}

/** "Name: Earendil Demo → Earendil Ground" per change; v1 reads "Created." */
export function changeLines(v: AccountVersion, first: boolean): readonly string[] {
  if (v.changes.length === 0) return [first ? "Created." : "No field changes recorded."];
  return v.changes.map(
    (c) => `${c.label ?? c.field}: ${valueText(c.before)} → ${valueText(c.after)}`,
  );
}
