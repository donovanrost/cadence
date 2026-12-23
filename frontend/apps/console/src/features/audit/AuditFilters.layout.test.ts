import { computed, ref } from "vue";
import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import AuditFilters from "./AuditFilters.vue";

describe("the audit filters take a fixed place before the people read lands (QA-MS303)", () => {
  it("gives every select a width that does not depend on its options", () => {
    const w = mount(AuditFilters, {
      props: {
        actor: { id: ref(null), options: computed(() => []), set: () => {} } as never,
        kind: "",
        kindOptions: [{ value: "", label: "All" }],
        missionOptions: [{ value: "", label: "All missions" }],
        exporter: { busy: ref(false), note: ref(null), run: () => {} } as never,
        missionId: "",
      },
    });
    const selects = w.findAll("select");
    expect(selects.length).toBeGreaterThanOrEqual(3);
    for (const s of selects) {
      const wrap = s.element.closest("[data-filter]");
      expect(wrap?.className ?? "").toContain("w-full");
    }
    w.unmount();
  });
});
