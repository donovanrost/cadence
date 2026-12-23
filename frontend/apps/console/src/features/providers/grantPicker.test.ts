import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { decode, missionId, organizationId, type SessionOrganization } from "@/api/index.ts";
import { detailReader } from "./api.ts";
import GrantMissionSheet from "./GrantMissionSheet.vue";
import type { AccountDetail } from "./grants.ts";

/**
 * QA-13301: the grant sheet offers the missions the server says are grantable. It used to subtract
 * the grants it held, which are cut at 500: a mission whose active grant was past the cut was offered
 * again.
 */
const organization: SessionOrganization = {
  id: organizationId("o"),
  slug: "o",
  name: "O",
  role: "member",
  capabilities: [],
  missions: [
    { id: missionId("m1"), slug: "m1", name: "Earendil" },
    { id: missionId("m2"), slug: "m2", name: "Beren" },
  ],
};
const grant = (over: object) => ({
  id: "g",
  version: 1,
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
const detail = (over: object): AccountDetail => {
  const r = decode(detailReader, {
    account: {
      id: "a",
      version: 1,
      credential: { ref: "…x", version: 1, status: "active" },
      guardrails: { allowed_services: null, allowed_stations: null },
    },
    // Beren's active grant is one of the grants past the cut: it is not in the list.
    grants: [grant({ id: "g1", state: "revoked" })],
    grantable_missions: [{ id: "m1", name: "Earendil" }],
    grantable_total: 1,
    permissions: [],
    ...over,
  });
  if (!r.ok) throw new Error(r.error.message);
  return r.value;
};

const labels = (w: Pick<ReturnType<typeof mount>, "findAll">) =>
  w
    .findAll("option")
    .map((o) => o.text())
    .filter((t) => t !== "" && !t.startsWith("Choose"));

describe("the grant sheet's mission picker", () => {
  it("offers what the server says is grantable, however many grants were cut", () => {
    const w = mount(GrantMissionSheet, { props: { organization, detail: detail({}) } });
    expect(labels(w)).toEqual(["Earendil"]);
  });

  it("says the first of how many when the server's page is shorter than its total", () => {
    const w = mount(GrantMissionSheet, {
      props: { organization, detail: detail({ grantable_total: 80 }) },
    });
    expect(w.text()).toContain("First 1 of 80 missions without a grant.");
  });
});
