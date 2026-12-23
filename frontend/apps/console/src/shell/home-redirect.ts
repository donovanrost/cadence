import type { Session } from "@/api/session.ts";
import { defaultMission, type MissionRef } from "./last-mission.ts";

/**
 * `/console` and `/console/:org` have no screen of their own: they go to the last (or first)
 * mission's Now. App.vue does it while the boot screen is still up, so the rail's width is in the
 * first frame of the page the operator sees (QA-2001: redirecting from inside the shell moved
 * the whole content area 200 px when the rail mounted).
 */
export function homeTarget(
  routeName: unknown,
  orgSlug: string | undefined,
  session: Readonly<Session>,
): MissionRef | null {
  if (routeName !== "home" && routeName !== "org.home") return null;
  return defaultMission(session, orgSlug);
}
