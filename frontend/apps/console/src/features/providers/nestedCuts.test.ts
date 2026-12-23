import { flushPromises, mount, RouterLinkStub } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { decoders, organizationId } from "@/api/index.ts";
import AccountGrantsTable from "./AccountGrantsTable.vue";
import AccountHistory from "./AccountHistory.vue";
import type { AccountGrant } from "./api.ts";
import { restrictionText } from "./grants.ts";

// QA-2416 (R133): an account's grants, a grant's station and service lists and an account's
// history are cut with no server bound (readers: api.cap.test.ts); each screen says so.
afterEach(() => vi.unstubAllGlobals());

const grant = (over: Partial<AccountGrant> = {}): AccountGrant => ({
  id: "gr_1",
  version: 2,
  mission: { id: "m1", name: "Earendil" },
  state: "active",
  allowed_services: null,
  allowed_stations: null,
  max_quota: null,
  reason: null,
  granted_by: null,
  granted_at: "2026-11-12T14:03:00Z",
  revoked_by: null,
  revoked_at: null,
  revoke_reason: null,
  ...over,
});

describe("an account with more grants than the read lists", () => {
  it("says the first 1 of 4 grants under the table", () => {
    const grants = decoders.withOmitted([grant()], 3);
    const w = mount(AccountGrantsTable, { props: { grants, canManage: false } });
    expect(w.text()).toContain("Showing the first 1 of 4 grants.");
  });

  it("says nothing for a whole list", () => {
    const w = mount(AccountGrantsTable, { props: { grants: [grant()], canManage: false } });
    expect(w.text()).not.toContain("Showing the first");
  });
});

describe("a grant whose station and service lists were cut", () => {
  it("words the restriction with the count it left out", () => {
    const g = grant({
      allowed_stations: decoders.withOmitted(["SVB", "NLT"], 3),
      allowed_services: decoders.withOmitted(["uplink"], 1),
    });
    expect(restrictionText(g)).toBe(
      "Stations SVB, NLT (first 2 of 5) · Services uplink (first 1 of 2)",
    );
  });
});

describe("an account history cut at 1,000 versions", () => {
  it("says the first 1,000 of 1,003 versions, and never calls the oldest listed one Created", async () => {
    const body = {
      data: {
        id: "pa_1",
        name: "Northlight",
        current_version: 1_003,
        versions: Array.from({ length: 1_003 }, (_, i) => ({
          version: 1_003 - i,
          created_at: "2026-11-10T05:17:00Z",
          actor: null,
          changes: [],
        })),
      },
    };
    vi.stubGlobal(
      "fetch",
      vi.fn(async () => Response.json(body)),
    );
    const w = mount(AccountHistory, {
      props: { orgId: organizationId("org-1"), accountId: "pa_1" },
      global: { stubs: { RouterLink: RouterLinkStub } },
    });
    await flushPromises();
    expect(w.text()).toContain("Showing the first 1,000 of 1,003 versions.");
    // The oldest version listed is v4: the first three were left out, so it is not "Created."
    expect(w.text()).not.toContain("Created.");
  });
});
