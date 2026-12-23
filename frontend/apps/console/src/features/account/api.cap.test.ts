import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decode, omittedOf } from "@/api/decode.ts";
import { myInvitationsReader, sessionsReader } from "./api.ts";

afterEach(() => vi.restoreAllMocks());

describe("the account's lists past their caps (QA-2416)", () => {
  it("reads the first sessions and counts the rest", () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const sessions = Array.from({ length: 502 }, (_, n) => ({
      id: `s${n}`,
      started_at: "2026-11-10T09:00:00Z",
      expires_at: "2026-11-11T09:00:00Z",
      current: n === 0,
    }));
    const r = decode(sessionsReader, { sessions });
    expect(r.ok ? "" : r.error.message).toBe("");
    if (r.ok) {
      expect(r.value.sessions).toHaveLength(500);
      expect(omittedOf(r.value.sessions)).toBe(2);
    }
  });

  it("reads the first invitations and counts the rest", () => {
    vi.spyOn(console, "warn").mockImplementation(() => {});
    const invitations = Array.from({ length: 203 }, (_, n) => ({
      id: `inv_${n}`,
      organization: { id: `o${n}`, slug: `org-${n}`, name: `Org ${n}` },
      role: "member",
      invited_by: { name: "Mira K." },
      invited_at: "2026-11-10T09:00:00Z",
      expires_at: null,
    }));
    const r = decode(myInvitationsReader, { invitations });
    expect(r.ok ? "" : r.error.message).toBe("");
    if (r.ok) {
      expect(r.value.invitations).toHaveLength(200);
      expect(omittedOf(r.value.invitations)).toBe(3);
    }
  });
});
