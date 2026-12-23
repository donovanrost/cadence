import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { decode } from "@/api";
import RequirementsTable from "./RequirementsTable.vue";
import { listReader } from "./requirements.ts";

const router = createRouter({
  history: createMemoryHistory(),
  routes: [
    {
      path: "/requirements/:requirementId",
      name: "setup.contact-planning.requirement",
      component: { render: () => null },
    },
  ],
});

function row(spacecraft: Record<string, unknown>) {
  const r = decode(listReader, {
    requirements: [
      {
        id: "req_1",
        state: "active",
        version: 1,
        spacecraft,
        template_id: null,
        content: { earliest_start: "2026-11-14T00:00:00Z", latest_end: "2026-11-15T00:00:00Z" },
        updated_at: "2026-11-12T10:00:00Z",
        state_changed: {
          at: "2026-11-12T10:00:00Z",
          by: { kind: "user", id: "u1", name: "Mira K." },
          reason: null,
        },
      },
    ],
    next_cursor: null,
  });
  if (!r.ok) throw new Error(r.error.message);
  return r.value.requirements;
}

describe("requirement rows name the spacecraft with its SCID (QA-2517)", () => {
  it("prints Name · SCID, and a nameless craft with its SCID", () => {
    const w = mount(RequirementsTable, {
      props: {
        rows: [
          ...row({ id: "sc1", name: "EARENDIL-312", scid: 312 }),
          ...row({ id: "sc2", name: null, scid: 7 }),
        ],
        templates: [],
      },
      global: { plugins: [router] },
    });
    const links = w.findAll("tbody a").map((a) => a.text());
    expect(links).toEqual(["EARENDIL-312 · SCID 312", "Unknown spacecraft · SCID 7"]);
  });
});
