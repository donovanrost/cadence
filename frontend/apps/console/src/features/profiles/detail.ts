import type { Decoded } from "@/api";
import { formatCount } from "@/ui";
import { type ProfileDetail, field, rule, override, extraRoute } from "./api.ts";
export type ProfileRule = Decoded<typeof rule>;
export type ExtraRouteRow = Decoded<typeof extraRoute>;
export type ProfileOverride = Decoded<typeof override>;
export type ProfileField = Decoded<typeof field>;
export type ProfileSection = ProfileDetail["sections"][number];

/** A field's value as text: enum label, yes/no, number + unit, or "Not set". */
export function fieldText(f: ProfileField): string {
  // domain 9251b745: a null APID list means every APID the catalog defines.
  // compared-as-text: a schema field path, an open set the server's schema defines
  if (f.path === "handled_apids" && f.value === null) return "All of the catalog's APIDs";
  if (f.value === null)
    return f.default === null
      ? "Not set"
      : `Not set · default ${fieldText({ ...f, value: f.default, default: null })}`;
  // Enum and reference fields with choices (a catalog revision) read as the choice's label.
  if (f.enum) {
    const option = f.enum.find((o) => o.value === f.value);
    if (option) return option.label;
  }
  if (f.type === "boolean") return f.value === true ? "Yes" : "No";
  if (Array.isArray(f.value)) return f.value.map((v) => String(v)).join(", ");
  const text =
    typeof f.value === "number"
      ? formatCount(f.value)
      : typeof f.value === "string"
        ? f.value
        : JSON.stringify(f.value);
  return f.unit ? `${text} ${f.unit}` : text;
}
