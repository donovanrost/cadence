import { describe, expect, it } from "vite-plus/test";
import { decode, decoders } from "@/api";
import { peopleReader, serviceIdentitiesReader } from "./api.ts";

// QA-2416 (R127): a list that grows with members or service identities must not fail the read.
const member = (n: number) => ({
  user_id: `u${n}`,
  display_name: null,
  email: `u${n}@example.com`,
  role: "member",
  capabilities: [],
  joined_at: null,
});
const invitation = (n: number) => ({
  id: `inv${n}`,
  email: `i${n}@example.com`,
  role: "member",
  invited_by: { name: "Mira K." },
  sent_at: "2026-11-10T01:00:00Z",
  expires_at: null,
  status: "pending",
});
const identity = (n: number) => ({
  id: `s${n}`,
  name: `svc ${n}`,
  scope_summary: "org",
  capabilities: [],
  mission: null,
  last_used_at: null,
  key_created_at: null,
});

describe("people lists past their cap", () => {
  it("reads the first members and invitations and counts the rest", () => {
    const r = decode(peopleReader, {
      members: Array.from({ length: 10_005 }, (_, i) => member(i)),
      invitations: Array.from({ length: 10_003 }, (_, i) => invitation(i)),
      permissions: [],
    });
    if (!r.ok) throw r.error;
    expect(r.value.members).toHaveLength(10_000);
    expect(decoders.omittedOf(r.value.members)).toBe(5);
    expect(r.value.invitations).toHaveLength(10_000);
    expect(decoders.omittedOf(r.value.invitations)).toBe(3);
  });

  it("reads the first service identities and counts the rest", () => {
    const r = decode(serviceIdentitiesReader, {
      service_identities: Array.from({ length: 1_004 }, (_, i) => identity(i)),
      rotation_policy_days: null,
    });
    if (!r.ok) throw r.error;
    expect(r.value.service_identities).toHaveLength(1_000);
    expect(decoders.omittedOf(r.value.service_identities)).toBe(4);
  });
});
