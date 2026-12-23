import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import AuthLayout from "./AuthLayout.vue";

describe("auth layout (QA-MS203)", () => {
  it("top-aligns the card on a phone, so content landing in it does not move it", () => {
    const main = mount(AuthLayout, { slots: { default: "<p>x</p>" } }).get("main");
    expect(main.classes()).toContain("justify-start");
    expect(main.classes()).toContain("md:justify-center");
    expect(main.classes()).not.toContain("justify-center");
  });
});
