import {
  array,
  boolean,
  capped,
  integer,
  nullable,
  object,
  optional,
  string,
  timestamp,
  token,
  type Decoded,
} from "./decode.ts";
import { role } from "./entities.ts";
import { missionId, organizationId as organizationIdReader } from "./ids.ts";
import { request, type ApiResult } from "./http.ts";

/** Contract: docs/apogee/api/session.md (GET /api/v1/session). */
/** §12C: the id is a MissionId (what the API takes); the slug is only for routes. */
const mission = object({ id: missionId, slug: token, name: string });
const organization = object({
  id: organizationIdReader,
  slug: token,
  name: string,
  role: nullable(role),
  // bound: the capability vocabulary, a fixed list (apps/cadence_web/lib/cadence_web/console/capabilities.ex)
  capabilities: array(token, 256),
  // A tenant's missions grow without a server bound (SessionJSON maps every one): the first 10,000.
  missions: capped(mission, 10_000, "Session missions"),
});

export const sessionReader = object({
  user: object({ id: token, email: string, display_name: nullable(string) }),
  current_organization_id: nullable(organizationIdReader),
  admin_mode: boolean,
  /** api-ops L6: when admin mode ends (ISO); null when off or unknown. */
  admin_mode_expires_at: optional(nullable(timestamp)),
  platform_admin_eligible: boolean,
  /** api cfdf79f7: pending invitations for my email (L21; the org switcher footer). */
  pending_invitations_count: optional(nullable(integer)),
  /** #709: my unread notices, the same rows GET /account/notices lists (the account menu). */
  unread_notices_count: integer,
  // bound: the capability vocabulary, a fixed list (apps/cadence_web/lib/cadence_web/console/capabilities.ex)
  capabilities: array(token, 256),
  // A person's memberships have no server bound (SessionJSON maps every one): the first 10,000.
  organizations: capped(organization, 10_000, "Session organizations"),
  csrf_token: token,
  socket: object({ path: token }),
});

export type Session = Decoded<typeof sessionReader>;
export type SessionOrganization = Decoded<typeof organization>;
export type SessionMission = Decoded<typeof mission>;

export function fetchSession(signal?: AbortSignal): Promise<ApiResult<Session>> {
  return request("/session", sessionReader, signal ? { signal } : {});
}

/**
 * #664: signs this browser out (`DELETE /session`, 204). The server revokes the session, disconnects
 * its live sockets and drops the cookie; the caller then leaves with a full navigation, since the
 * CSRF token and every cached read belonged to that session.
 */
export function signOut(): Promise<ApiResult<null>> {
  return request("/session", () => null, { method: "DELETE" });
}
