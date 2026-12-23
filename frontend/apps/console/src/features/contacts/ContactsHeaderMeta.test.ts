import { createMemoryHistory, createRouter } from "vue-router";
import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import ContactsHeaderMeta from "./ContactsHeaderMeta.vue";

describe("the Contacts header meta holds its place on a phone (QA-MS303)", () => {
  it("takes its own line, two lines high, so a longer meta moves nothing", async () => {
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [{ path: "/", component: { render: () => null } }],
    });
    const w = mount(ContactsHeaderMeta, {
      props: { meta: "0 passes next 6 h", canBook: true },
      global: { plugins: [router], stubs: { ApButton: { template: "<a><slot /></a>" } } },
    });
    const cls = w.get("[data-testid=contacts-meta]").classes();
    expect(cls).toContain("max-md:basis-full");
    expect(cls).toContain("max-md:min-h-[34px]");
    w.unmount();
  });
});
