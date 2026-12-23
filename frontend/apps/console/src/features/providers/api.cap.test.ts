import { describe, expect, it } from "vite-plus/test";
import { decode, decoders } from "@/api";
import { accountsReader, detailReader, versionsReader } from "./api.ts";

// QA-2416 (R127): lists that grow with the organization's missions, grants or history thin out.
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
const account = (i: number, missions: unknown[] = []) => ({
  id: `pa_${i}`,
  name: `Account ${i}`,
  provider: { key: "ksat", label: "KSAT" },
  status: "connected",
  status_detail: null,
  expires_at: null,
  last_success_at: null,
  missions,
  added_at: "2026-11-10T00:00:00Z",
  added_by: null,
});
const grant = (i: number) => ({
  id: `g${i}`,
  version: 1,
  mission: { id: `m${i}`, name: `Mission ${i}` },
  state: "active",
  allowed_services: many(501, (n) => `svc${n}`),
  allowed_stations: null,
  max_quota: null,
  reason: null,
  granted_by: null,
  granted_at: "2026-11-10T00:00:00Z",
  revoked_by: null,
  revoked_at: null,
  revoke_reason: null,
});

describe("provider lists past their cap", () => {
  it("reads the first accounts, and the first missions of an account, and counts the rest", () => {
    const r = decode(accountsReader, {
      accounts: many(503, (i) =>
        account(i, i === 0 ? many(502, (n) => ({ id: `m${n}`, name: `Mission ${n}` })) : []),
      ),
      adapters: [],
      permissions: [],
    });
    if (!r.ok) throw r.error;
    expect(r.value.accounts).toHaveLength(500);
    expect(decoders.omittedOf(r.value.accounts)).toBe(3);
    expect(r.value.accounts[0]?.missions).toHaveLength(500);
    expect(decoders.omittedOf(r.value.accounts[0]?.missions ?? [])).toBe(2);
  });

  it("reads the first grants of an account and the first services of a guardrail", () => {
    const r = decode(detailReader, {
      account: {
        id: "pa_1",
        version: 1,
        credential: { ref: "vault://x", version: 1, status: "active" },
        guardrails: { allowed_services: many(504, (n) => `svc${n}`), allowed_stations: null },
      },
      grants: many(501, grant),
      grantable_missions: [],
      grantable_total: 0,
      permissions: [],
    });
    if (!r.ok) throw r.error;
    expect(r.value.grants).toHaveLength(500);
    expect(decoders.omittedOf(r.value.grants)).toBe(1);
    expect(decoders.omittedOf(r.value.account.guardrails.allowed_services ?? [])).toBe(4);
  });

  it("reads the first versions of an account's history and counts the rest", () => {
    const r = decode(versionsReader, {
      id: "pa_1",
      name: "Account",
      current_version: 1_002,
      versions: many(1_002, (i) => ({
        version: i + 1,
        created_at: "2026-11-10T00:00:00Z",
        actor: null,
        changes: [],
      })),
    });
    if (!r.ok) throw r.error;
    expect(r.value.versions).toHaveLength(1_000);
    expect(decoders.omittedOf(r.value.versions)).toBe(2);
  });
});
