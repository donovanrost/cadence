import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { decode, organizationId } from "@/api";
import type { SessionOrganization } from "@/api";
import AccountMissions from "./AccountMissions.vue";
import AccountsTable from "./AccountsTable.vue";
import { accountsReader } from "./api.ts";

// QA-2416 (R131): an account's missions are cut at 500; the detail says so and the table counts them all.
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
const read = (n: number) => {
  const r = decode(accountsReader, {
    accounts: [
      {
        id: "pa_1",
        name: "Account 1",
        provider: { key: "ksat", label: "KSAT" },
        status: "connected",
        status_detail: null,
        expires_at: null,
        last_success_at: null,
        missions: many(n, (i) => ({ id: `m${i}`, name: `Mission ${i}` })),
        added_at: "2026-11-10T00:00:00Z",
        added_by: null,
      },
    ],
    adapters: [],
    permissions: [],
  });
  if (!r.ok) throw new Error(r.error.message);
  const [account] = r.value.accounts;
  if (!account) throw new Error("no account");
  return account;
};
const org: SessionOrganization = {
  id: organizationId("org-1"),
  slug: "o",
  name: "Org",
  role: null,
  capabilities: [],
  missions: [],
};

describe("an account granted to more than 500 missions", () => {
  it("says the first 500 of 502 missions are listed", () => {
    const w = mount(AccountMissions, {
      props: { organization: org, missions: read(502).missions },
      global: { stubs: { RouterLink: true } },
    });
    expect(w.text()).toContain("Showing the first 500 of 502 missions.");
  });

  it("counts every mission in the table, not the first 500", () => {
    const w = mount(AccountsTable, {
      props: { accounts: [read(502)] },
      global: { stubs: { RouterLink: true } },
    });
    expect(w.text()).toContain("502");
    expect(w.text()).not.toMatch(/\b500\b/);
  });
});
