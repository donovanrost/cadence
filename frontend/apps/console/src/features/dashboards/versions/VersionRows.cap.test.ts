import { mount } from "@vue/test-utils";
import { markRaw } from "vue";
import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import { versionsReply } from "../editor/contracts.ts";
import VersionRows from "./VersionRows.vue";

/** QA-2416 (R127): a history past 200 versions shows the newest 200 and says how many are not shown. */
describe("version history past its cap", () => {
  it("says the newest 200 of 203 are shown", () => {
    const versions = Array.from({ length: 203 }, (_, i) => ({
      version: 203 - i,
      kind: "save",
      based_on_version: null,
      saved_by: null,
      saved_at: "2026-11-08T00:00:00Z",
      message: null,
      current: i === 0,
    }));
    const r = decode(versionsReply, { current_version: 203, versions });
    if (!r.ok) throw new Error(r.error.message);
    const w = mount(VersionRows, {
      // The screen holds the read in a shallowRef, so the list keeps its identity; markRaw does the same here.
      props: {
        rows: markRaw(r.value.versions as unknown[]) as typeof r.value.versions,
        selected: [],
        canRestore: false,
      },
    });
    expect(w.findAll("li")).toHaveLength(201);
    expect(w.text()).toContain("The newest 200 of 203 versions; 3 older are not shown.");
  });
});
