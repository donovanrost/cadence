import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import type { MissionBinding } from "./api/index.ts";
import type { BindingRow } from "./bindings.ts";
import BindingsTable from "./BindingsTable.vue";

function rows(): MissionBinding[] {
  const bind = (id: string, logical: string, shared: boolean): MissionBinding =>
    ({
      id,
      logical_source: logical,
      realm: "flight",
      data_source: { id: "ds-1", display_name: "Cadence managed store" },
      status: "active",
      shared,
    }) as MissionBinding;
  return [bind("b-1", "flight_telemetry", false), bind("b-2", "default_telemetry", true)];
}

function render(props: { canManage: boolean; platformAdmin: boolean }) {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/s/:sourceId", name: "setup.data-sources", component: { render: () => null } },
    ],
  });
  return mount(BindingsTable, {
    props: {
      rows: rows(),
      canSwitch: (b: BindingRow) => (b.shared ? props.platformAdmin : props.canManage),
      reads: (b: BindingRow) => ({
        label: "Cadence managed store",
        to: { name: "setup.data-sources" as const, params: { sourceId: b.id } },
      }),
    },
    global: { plugins: [router] },
    attachTo: document.body,
  });
}

describe("bindings table rule 9: one menu per row", () => {
  it("folds Switch… and History into one labelled menu, and returns focus to it", async () => {
    const w = render({ canManage: true, platformAdmin: false });
    expect(w.findAll("button").filter((b) => b.text() === "History")).toHaveLength(0);
    const triggers = w.findAll('button[aria-haspopup="menu"]');
    expect(triggers.map((t) => t.attributes("aria-label"))).toEqual([
      "Actions for flight_telemetry",
      "Actions for default_telemetry",
    ]);
    await triggers[0]?.trigger("click");
    const items = w.findAll('[role="menuitem"]').map((i) => i.text());
    expect(items).toEqual(["Switch…", "History"]);
    await w.findAll('[role="menuitem"]')[0]?.trigger("click");
    expect(w.emitted("switch")).toHaveLength(1);
    expect(document.activeElement).toBe(triggers[0]?.element);
    w.unmount();
  });

  it("offers a platform-wide binding's Switch… only to a platform admin; History stays", async () => {
    const w = render({ canManage: true, platformAdmin: false });
    await w.findAll('button[aria-haspopup="menu"]')[1]?.trigger("click");
    expect(w.findAll('[role="menuitem"]').map((i) => i.text())).toEqual(["History"]);
    await w.findAll('[role="menuitem"]')[0]?.trigger("click");
    expect(w.emitted("history")).toHaveLength(1);
    w.unmount();
  });
});
