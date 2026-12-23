import { mount, RouterLinkStub } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import PeopleTable from "./PeopleTable.vue";
import type { Member } from "./api.ts";

/** QA-2518 (R95): a 500-member organization draws a window of its people. */
const member = (i: number): Member => ({
  user_id: `user-${i}`,
  display_name: `Person ${i}`,
  email: `p${i}@example.com`,
  role: "member",
  capabilities: [],
  joined_at: null,
});

const drawn = (n: number) => {
  const w = mount(PeopleTable, {
    props: { rows: Array.from({ length: n }, (_, i) => member(i)) },
    global: { stubs: { RouterLink: RouterLinkStub } },
  });
  const count = w.findAll("tbody tr:not([aria-hidden])").length;
  w.unmount();
  return count;
};

describe("PeopleTable rows (QA-2518)", () => {
  it("draws all of 50 and a window of 500", () => {
    expect(drawn(50)).toBe(50);
    expect(drawn(500)).toBeLessThanOrEqual(60);
  });
});
