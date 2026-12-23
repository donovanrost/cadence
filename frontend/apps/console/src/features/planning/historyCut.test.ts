import { flushPromises, mount, RouterLinkStub } from "@vue/test-utils";
import { afterEach, beforeEach, describe, expect, it, vi } from "vite-plus/test";
import { decoders, missionId, scid, spacecraftId } from "@/api/index.ts";
import { fakeServer } from "@/features/fleet/fixtures.test-support.ts";
import type { TemplateDetail } from "./api/index.ts";
import type { RequirementDetail } from "./requirements.ts";
import RequirementView from "./RequirementView.vue";
import { openDrafts, supersedeSentence, type SupersededDraft } from "./supersedes.ts";
import TemplateLinks from "./TemplateLinks.vue";
import TemplateView from "./TemplateView.vue";

// QA-2416 (R133): version histories, the drafts an edit supersedes and a day's templates are cut
// with no server bound (the readers' cuts are proven in readers.cap.test.ts); each screen says so.
beforeEach(() =>
  vi.stubGlobal(
    "fetch",
    vi.fn(async () => new Response("{}", { status: 404 })),
  ),
);
afterEach(() => vi.unstubAllGlobals());

const version = (n: number) => ({ version: n, created_at: "2026-11-10T01:00:00Z", actor: null });
const versions = () => decoders.withOmitted([version(2), version(1)], 3);
const requirement: RequirementDetail = {
  id: "req_1",
  state: "active",
  version: 2,
  spacecraft: { id: spacecraftId("sc_1"), name: "EARENDIL-1", scid: scid(1) },
  template_id: null,
  template_version: null,
  content: {},
  updated_at: "2026-11-20T06:00:00Z",
  state_changed: null,
  rule_summary: null,
  versions: versions(),
  held_by: null,
  permissions: ["planning.requirement.edit"],
};
const template: TemplateDetail = {
  id: "t1",
  name: "Block 1 daily",
  state: "active",
  version: 2,
  target: null,
  applies_to: "All",
  applies_to_count: 3,
  rule_summary: "daily",
  priority: "normal",
  document: {},
  versions: versions(),
  state_changed: undefined,
};

describe("a history cut at 500 versions", () => {
  it("says the first 2 of 5 versions of a requirement", () => {
    const w = mount(RequirementView, {
      props: { missionId: missionId("m1"), requirement, endable: false, canEdit: false },
      global: { stubs: { RequirementPlanning: true, RouterLink: RouterLinkStub } },
    });
    expect(w.text()).toContain("Showing the first 2 of 5 versions.");
    expect(w.text()).toContain("5 versions");
  });

  it("says the first 2 of 5 versions of a template", () => {
    const w = mount(TemplateView, {
      props: { missionId: missionId("m1"), template, canEdit: false },
      global: { stubs: { TemplateLifecycle: true, RouterLink: RouterLinkStub } },
    });
    expect(w.text()).toContain("Showing the first 2 of 5 versions.");
    expect(w.text()).toContain("5 versions");
  });
});

describe("a day's templates cut at 1,000", () => {
  it("says the first 1,000 of 1,003 templates", async () => {
    const server = fakeServer({
      "/contact-planning/requirements/by-template": {
        data: {
          day: "2026-11-14",
          templates: Array.from({ length: 1_003 }, (_, i) => ({
            template: { id: `t${i}`, name: `T${i}`, state: "active" },
            count: 1,
            active_count: 1,
          })),
        },
      },
    });
    vi.stubGlobal("fetch", server.stub);
    const w = mount(TemplateLinks, {
      props: { missionId: missionId("m1") },
      global: { stubs: { RouterLink: RouterLinkStub } },
    });
    await flushPromises();
    expect(w.text()).toContain("Showing the first 1,000 of 1,003 templates.");
  });
});

const draft = (n: number, state: SupersededDraft["state"] = "draft"): SupersededDraft => ({
  plan: { id: `p${n}` as never, version: 1 },
  day: "2026-11-14",
  author: null,
  state,
});

describe("the drafts an edit supersedes, cut at 500", () => {
  it("keeps the count of drafts left out through the open-drafts filter", () => {
    const read = decoders.withOmitted([draft(1), draft(2, "superseded")], 3);
    const open = openDrafts(read);
    expect(open).toHaveLength(1);
    expect(decoders.omittedOf(open)).toBe(3);
  });

  it("counts every draft in the sentence and says how many are not named", () => {
    const open = openDrafts(decoders.withOmitted([draft(1), draft(2)], 3));
    const text = supersedeSentence(open, 3, "u1");
    expect(text).toContain("supersedes 5 open drafts");
    expect(text).toContain(", and 3 more");
  });

  it("is unchanged when nothing was left out", () => {
    const text = supersedeSentence(openDrafts([draft(1)]), 3, "u1");
    expect(text).toContain("supersedes 1 open draft:");
    expect(text).not.toContain("more");
  });
});
