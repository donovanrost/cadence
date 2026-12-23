import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode } from "./decode.ts";
import { sessionReader } from "./session.ts";

afterEach(() => vi.restoreAllMocks());

const body = (organizations: unknown[]) => ({
  user: { id: "user_1", email: "a@example.com", display_name: null },
  current_organization_id: "org_1",
  admin_mode: false,
  platform_admin_eligible: false,
  capabilities: [],
  organizations,
  csrf_token: "token",
  socket: { path: "/socket" },
  unread_notices_count: 0,
});
const org = (n: number, missions: unknown[] = []) => ({
  id: `org_${n}`,
  slug: `org-${n}`,
  name: `Org ${n}`,
  role: "member",
  capabilities: [],
  missions,
});

describe("the session past its list caps (QA-2416)", () => {
  it("still reads when an organization has more missions than the cap (the console must open)", () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const missions = Array.from({ length: 10_003 }, (_, n) => ({
      id: `m${n}`,
      slug: `m-${n}`,
      name: `M${n}`,
    }));
    const r = decode(sessionReader, body([org(1, missions)]));
    expect(r.ok ? "" : r.error.message).toBe("");
    if (r.ok) expect(r.value.organizations[0]?.missions).toHaveLength(10_000);
  });

  it("still reads when the person belongs to more organizations than the cap", () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const orgs = Array.from({ length: 10_002 }, (_, n) => org(n));
    const r = decode(sessionReader, body(orgs));
    expect(r.ok ? "" : r.error.message).toBe("");
    if (r.ok) expect(r.value.organizations).toHaveLength(10_000);
  });
});
