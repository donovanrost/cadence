import { codeOf, recordOf } from "@/api";
import { type ApiError, outcomeUnknown } from "@/api";

export type ServiceFailure = Readonly<{
  text: string | null;
  fields: Readonly<Record<string, string>>;
}>;

/** O6 errors in words; invalid fields inline (name, mission_id); U20 on a dropped connection. */
export function serviceFailure(e: ApiError): ServiceFailure {
  const code = codeOf(e);
  if (code === "invalid_params" && "details" in e && e.details && typeof e.details === "object") {
    const fields: Record<string, string> = {};
    for (const [k, v] of Object.entries(recordOf(e.details) ?? {})) {
      const t = Array.isArray(v) ? v.filter((x) => typeof x === "string").join(" ") : v;
      if (typeof t === "string" && t) fields[k] = t;
    }
    const inline = Object.keys(fields).every((k) => k === "name" || k === "mission_id");
    return { text: inline ? null : "Nothing was created. Check the fields.", fields };
  }
  if (code === "service_identity_not_found")
    return {
      text: "This service identity isn't active any more. The list has been reloaded.",
      fields: {},
    };
  if (e.kind === "forbidden")
    return { text: "Only an organization admin can manage service identities.", fields: {} };
  if (outcomeUnknown(e))
    return {
      text: "No clear answer from the server, so it may or may not have changed. Reload before trying again; a token issued meanwhile can't be shown again, so rotate if you need one.",
      fields: {},
    };
  return { text: `Nothing changed. ${"message" in e ? e.message : ""}`.trim(), fields: {} };
}
