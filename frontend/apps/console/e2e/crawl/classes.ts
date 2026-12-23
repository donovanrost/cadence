import type { RouteRow } from "./route-table.ts";

/** The screen classes of `docs/qa/targets.json` `screen.classes`. */
export type ScreenClass = "ops" | "setup" | "admin" | "data";

/**
 * The `data` class of `targets.json`: screens whose cost grows with history or points. A bare name
 * is the route; `name[tab=...]` is one Investigate tab (DEC-D1-1 item 4).
 */
export const DATA_ROUTES: readonly string[] = [
  "ops.dashboard",
  "ops.telemetry",
  "ops.timeline",
  "ops.contacts.history",
  "org.audit",
  "admin.audit",
];

/** Investigate tabs read as data class (DEC-D1-1 item 4). */
export const DATA_TABS: readonly string[] = ["telemetry", "history", "points"];

/** The class a visit is graded in: `meta.mode` unless the route (or its tab) is named data. */
export function classOf(
  route: RouteRow,
  params: Readonly<Record<string, string | undefined>> = {},
): ScreenClass {
  if (DATA_ROUTES.includes(route.name)) return "data";
  if (route.name === "ops.spacecraft" && DATA_TABS.includes(params["tab"] ?? "")) return "data";
  if (route.public || route.name.startsWith("auth.")) return "admin";
  switch (route.mode ?? "") {
    case "ops":
    case "takeover":
      return "ops";
    case "setup":
      return "setup";
    case "admin":
    case "account":
      return "admin";
    default:
      // Redirect-only records (`home`, `mission.home`, `ops.contact`) have no mode of their own.
      return route.name.startsWith("setup.")
        ? "setup"
        : route.name.startsWith("org.")
          ? "setup"
          : "ops";
  }
}
