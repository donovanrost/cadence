import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { decoders } from "@/api/index.ts";
import ProviderAddFields from "./ProviderAddFields.vue";
import { blankAdd, type ProviderOptions } from "./providers.ts";

// QA-2416 (R133): the grants offered to a mission are cut at 200 with no server bound; the account
// select says so.
const grant = (i: number) => ({
  id: `g-${i}`,
  version: 1,
  account: { id: "a-1", name: `Account ${i}`, provider: { key: "ksat", label: "KSAT" } },
});
const options = (omitted: number): ProviderOptions => ({
  grants: decoders.withOmitted([grant(1), grant(2)], omitted),
  policy_modes: [],
  deadline_behaviors: [],
});
const draft = blankAdd;

describe("a mission offered more account grants than the read lists", () => {
  it("says the first 2 of 5 account grants under the Account select", () => {
    const w = mount(ProviderAddFields, {
      props: { options: options(3), errors: {}, modelValue: draft },
    });
    expect(w.text()).toContain("First 2 of 5 account grants.");
  });

  it("says nothing for a whole list", () => {
    const w = mount(ProviderAddFields, {
      props: { options: options(0), errors: {}, modelValue: draft },
    });
    expect(w.text()).not.toContain("account grants.");
  });
});
