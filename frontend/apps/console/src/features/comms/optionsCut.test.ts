import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { missionId } from "@/api";
import ProviderTransportForm from "./ProviderTransportForm.vue";

// QA-2416 (R133): the provider, service and delivery choices of a provider transport are cut at
// 200 with no server bound; each select says "First 200 of 203".
afterEach(() => vi.unstubAllGlobals());
const many = <T>(n: number, make: (i: number) => T) => Array.from({ length: n }, (_, i) => make(i));
const options = {
  providers: many(203, (i) => ({ id: `prov_${i}`, version: 1, name: `Provider ${i}` })),
  services: many(202, (i) => ({ id: `svc_${i}`, version: 1, name: `Service ${i}` })),
  deliveries: many(201, (i) => ({
    id: `dlv_${i}`,
    version: 1,
    name: `Delivery ${i}`,
    egress_addresses_ready: true,
    delivery_auth: "plaintext",
  })),
  preview: null,
  errors: [],
};

describe("a provider transport offered more choices than the read lists", () => {
  it("says so under the provider, service and delivery selects", async () => {
    vi.stubGlobal(
      "fetch",
      vi.fn(() =>
        Promise.resolve(new Response(JSON.stringify({ data: options }), { status: 200 })),
      ),
    );
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: "/", name: "home", component: { template: "<div />" } }],
    });
    const w = mount(ProviderTransportForm, {
      props: {
        missionId: missionId("m-1"),
        entityId: null,
        document: { display_name: "x", mission_provider_id: "prov_1", service_profile_ref: null },
        done: { name: "home" },
      },
      global: { plugins: [router] },
    });
    await flushPromises();
    expect(w.text()).toContain("First 200 of 203 providers.");
    expect(w.text()).toContain("First 200 of 202 service profiles.");
    expect(w.text()).toContain("First 200 of 201 delivery profiles.");
  });
});
