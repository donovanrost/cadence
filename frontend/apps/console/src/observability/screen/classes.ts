/** The budget class of a screen (docs/qa/targets.json `screen.classes`). */
export type ScreenClass = "ops" | "setup" | "admin" | "data";

const DATA: ReadonlySet<string> = new Set([
  "ops.dashboard",
  "ops.telemetry",
  "ops.timeline",
  "ops.contacts.history",
  "org.audit",
  "admin.audit",
]);

/** `route` is a route name; the tracker hands it over as text, so any text classifies (unknown names read as admin). */
export function screenClass(route: string): ScreenClass {
  if (DATA.has(route)) return "data";
  if (route.startsWith("ops.") || route === "mission.home") return "ops";
  if (route.startsWith("setup.") || route.startsWith("org.")) return "setup";
  return "admin";
}
