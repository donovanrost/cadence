import { mount, RouterLinkStub } from "@vue/test-utils";
import { describe, expect, it, vi } from "vite-plus/test";
import { ref } from "vue";
import ConfigStatusView from "./ConfigStatusView.vue";
import type { MissionId } from "@/api/index.ts";

const state = ref<{ status: string; value?: unknown }>({ status: "loading" });
vi.mock("./useConfigState.ts", () => ({ useConfigState: () => ({ state }) }));
vi.mock("@/shell", () => ({
  outageText: () => "",
  useMissionScope: () => ref({ mission: { name: "M" } }),
  useRuntimeStatus: () => ref(null),
}));

const view = () =>
  mount(ConfigStatusView, {
    props: { missionId: "m1" as MissionId },
    global: { stubs: { RouterLink: RouterLinkStub } },
  });

describe("top bar config status reserves its slot (QA-5702)", () => {
  it("has its box, empty and hidden from readers, before the read lands", () => {
    state.value = { status: "loading" };
    const slot = view().get("[data-config-status-pending]");
    expect(slot.classes()).toContain("min-w-[8rem]");
    expect(slot.attributes("aria-hidden")).toBe("true");
    expect(slot.text()).toBe("");
  });
  it("keeps the same minimum width once the revision is drawn", () => {
    state.value = { status: "ready", value: { head: { revision: 5 }, change_set: null } };
    const w = view();
    expect(w.find("[data-config-status-pending]").exists()).toBe(false);
    expect(w.findComponent(RouterLinkStub).classes()).toContain("min-w-[8rem]");
  });
});
