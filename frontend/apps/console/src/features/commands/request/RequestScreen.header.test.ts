import { computed, defineComponent, h, ref } from "vue";
import { mount } from "@vue/test-utils";
import { describe, expect, it, vi } from "vite-plus/test";

const state = ref<{ status: string }>({ status: "loading" });
vi.mock("vue-router", () => ({
  useRoute: () => ({ params: { requestId: "g1" } }),
}));
vi.mock("./useRequest.ts", () => ({
  useRequest: () => ({
    group: { state },
    queue: { state: ref({ status: "loading" }) },
    review: { state: ref({ status: "loading" }) },
    nameOf: () => "",
    refetch: () => {},
    viewerId: null,
    missionId: computed(() => "m"),
  }),
}));
vi.mock("../access.ts", () => ({ useCommandAccess: () => ({}) }));
vi.mock("./ApproveView.vue", () => ({ default: { render: () => null } }));
vi.mock("./UplinkView.vue", () => ({ default: { render: () => null } }));
vi.mock("@/shell/index.ts", () => ({
  TakeoverHeader: defineComponent({
    props: ["title"],
    setup: (p: { title: string }) => () =>
      h("header", { "data-testid": "takeover" }, String(p.title)),
  }),
}));

import RequestScreen from "./RequestScreen.vue";

describe("the request screen's takeover header does not wait for the group (QA-MS303)", () => {
  it("renders the header while the group read is pending", () => {
    const w = mount(RequestScreen);
    expect(w.find("[data-testid=takeover]").exists()).toBe(true);
    w.unmount();
  });
});
