import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import PagedTailAge from "./PagedTailAge.vue";

describe("PagedTailAge (QA-5202)", () => {
  it("says nothing while the tail is under a minute old", () => {
    const w = mount(PagedTailAge, { props: { tailReadAt: new Date(Date.now() - 10_000) } });
    expect(w.text()).toBe("");
  });
  it("names the UTC time the tail was read once it is older", () => {
    const w = mount(PagedTailAge, {
      props: { tailReadAt: new Date("2020-01-01T02:41:17Z") },
    });
    expect(w.text()).toContain("as of 02:41Z");
  });
  it("says nothing when every row came with the first page", () => {
    expect(mount(PagedTailAge, { props: { tailReadAt: null } }).text()).toBe("");
  });
});
