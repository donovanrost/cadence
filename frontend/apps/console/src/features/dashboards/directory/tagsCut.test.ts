import { mount } from "@vue/test-utils";
import { expect, it } from "vite-plus/test";
import DirectoryToolbar from "./DirectoryToolbar.vue";

/** QA-13301: the tag filter says when the tags it offers are the first of more. */
const query = {
  q: "",
  tags: [],
  starred: false,
  archived: false,
  sort: "updated",
  page: 1,
} as const;

it("names the cut in the first option, and adds no row", () => {
  const cut = mount(DirectoryToolbar, {
    props: { query, tags: ["a", "b"], tagsNote: " (first 512 of 515)" },
  });
  const options = cut.findAll("option").map((o) => o.text());
  expect(options).toContain("All tags (first 512 of 515)");
  expect(options.filter((o) => o.startsWith("All tags"))).toHaveLength(1);
  const whole = mount(DirectoryToolbar, { props: { query, tags: ["a"] } });
  expect(whole.findAll("option").map((o) => o.text())).toContain("All tags");
});
