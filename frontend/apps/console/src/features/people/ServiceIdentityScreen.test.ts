import { flushPromises, mount } from "@vue/test-utils";
import { createMemoryHistory, createRouter } from "vue-router";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import ServiceIdentityScreen from "./ServiceIdentityScreen.vue";

const who = vi.hoisted(() => ({ admin: false }));
vi.mock("@/shell/index.ts", async (original) => {
  const { computed } = await import("vue");
  return {
    ...(await original<typeof import("@/shell/index.ts")>()),
    useSession: () => ({}),
    canAdministerOrganization: () => who.admin,
    useConsoleScope: () =>
      computed(() => ({
        kind: "organization",
        organization: { id: "org-1", slug: "reflect", name: "Reflect Orbital", missions: [] },
      })),
  };
});

afterEach(() => vi.unstubAllGlobals());

async function open(admin: boolean) {
  who.admin = admin;
  const fetched = vi.fn(() => Promise.resolve(new Response("{}", { status: 403 })));
  vi.stubGlobal("fetch", fetched);
  const blank = { render: () => null };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/people/services/:serviceId", name: "org.people.service", component: blank },
      { path: "/people", name: "org.people", component: blank },
    ],
  });
  await router.push("/people/services/svc-1");
  const w = mount(ServiceIdentityScreen, { global: { plugins: [router] } });
  await flushPromises();
  return { w, fetched };
}

describe("ServiceIdentityScreen (QA-1602)", () => {
  it("asks nothing and says who sees it when the member can't administer the organization", async () => {
    const { w, fetched } = await open(false);
    expect(fetched).not.toHaveBeenCalled();
    expect(w.text()).toContain("Org admins see this.");
    expect(w.text()).not.toContain("Loading");
    expect(w.findAll("h1")).toHaveLength(1);
  });

  it("reads the service identities once for an administrator", async () => {
    const { fetched } = await open(true);
    expect(fetched).toHaveBeenCalledTimes(1);
  });
});
