import { describe, expect, it } from "vite-plus/test";
import { missionId, organizationId } from "@/api/index.ts";
import type { Session, SessionOrganization } from "@/api/session.ts";
import { homeTarget } from "./home-redirect.ts";

const org = (slug: string, missions: readonly string[]): SessionOrganization => ({
  id: organizationId(slug),
  slug,
  name: slug,
  role: "member",
  capabilities: [],
  missions: missions.map((m) => ({ id: missionId(m), slug: m, name: m })),
});

const session: Session = {
  user: { id: "u", email: "u@example.com", display_name: null },
  current_organization_id: null,
  admin_mode: false,
  platform_admin_eligible: false,
  admin_mode_expires_at: null,
  pending_invitations_count: null,
  unread_notices_count: 0,
  capabilities: [],
  organizations: [org("acme", ["leo"]), org("zed", [])],
  csrf_token: "t",
  socket: { path: "/socket" },
};

describe("homeTarget", () => {
  it("names the first mission for the console home and the organization home", () => {
    expect(homeTarget("home", undefined, session)).toEqual({ org: "acme", mission: "leo" });
    expect(homeTarget("org.home", "acme", session)).toEqual({ org: "acme", mission: "leo" });
  });

  it("has no target for other routes or an organization without missions", () => {
    expect(homeTarget("ops.now", undefined, session)).toBeNull();
    expect(homeTarget("org.home", "zed", session)).toBeNull();
  });
});
