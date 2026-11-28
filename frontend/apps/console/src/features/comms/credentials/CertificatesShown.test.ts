import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import TokenShown from "@/features/admin/TokenShown.vue";
import CertificatesShown from "./CertificatesShown.vue";

afterEach(() => Reflect.deleteProperty(navigator, "clipboard"));

const clipboard = (writeText: () => Promise<void>) =>
  Object.defineProperty(navigator, "clipboard", {
    value: { writeText: vi.fn(writeText) },
    configurable: true,
  });

describe("Copy says what happened (#1256 review)", () => {
  it("announces Copied, or that a certificate couldn't be copied, in a status", async () => {
    const w = mount(CertificatesShown, {
      props: { certificate: "LEAF", issuer: "CA", expiresAt: null },
    });
    const statuses = () => w.findAll("span[role=status]").map((s) => s.text());
    expect(statuses()).toEqual(["", ""]);
    clipboard(() => Promise.resolve());
    await w.get("button[aria-label='Copy the client certificate']").trigger("click");
    await flushPromises();
    clipboard(() => Promise.reject(new Error("denied")));
    await w.get("button[aria-label='Copy the issuer certificate']").trigger("click");
    await flushPromises();
    expect(statuses()).toEqual(["Copied.", "Couldn't copy: download the file instead."]);
    w.unmount();
  });

  it("does the same for a service identity's token", async () => {
    clipboard(() => Promise.reject(new Error("denied")));
    const w = mount(TokenShown, { props: { token: "tok", modelValue: false } });
    await w
      .findAll("button")
      .find((b) => b.text() === "Copy")
      ?.trigger("click");
    await flushPromises();
    expect(w.get("span[role=status]").text()).toBe(
      "Couldn't copy: select the token and copy it by hand.",
    );
    w.unmount();
  });
});
