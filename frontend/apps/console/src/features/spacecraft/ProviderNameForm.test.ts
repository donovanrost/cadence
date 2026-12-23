import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { missionId } from "@/api/index.ts";
import { configWith } from "./config.fixtures.ts";
import ProviderNameForm from "./ProviderNameForm.vue";

// useConfigState listens for config changes live.
vi.mock("@/live", async (original) => ({
  ...(await original<typeof import("@/live")>()),
  useMissionInvalidation: () => undefined,
}));
afterEach(() => vi.unstubAllGlobals());

/** #1201: "Provider name for this spacecraft" on Setup › Spacecraft › one › Routing. */
const ENDPOINT = "spacecraft_runtime:sc-312";
const endpoint = (e: Partial<{ exists: boolean; source_ref: string | null }> = {}) => ({
  id: ENDPOINT,
  exists: true,
  source_ref: null,
  ...e,
});
const go = {
  verdict: "go",
  checks: [{ key: "validation", verdict: "go", items: [] }],
  effects: [],
};
const taken = {
  verdict: "no_go",
  checks: [
    {
      key: "validation",
      verdict: "no_go",
      items: [
        {
          kind: "source_endpoint",
          entity_id: ENDPOINT,
          errors: [
            {
              path: "source_ref",
              message:
                "Another source endpoint of this spacecraft already uses this provider reference.",
              code: "source_ref_taken",
            },
          ],
        },
      ],
    },
  ],
  effects: [],
};
/** The open set stages "E312" for the managed endpoint; the head is r6, so it applies with r7. */
function stagedConfig() {
  const config = configWith([
    {
      kind: "source_endpoint",
      entity_id: ENDPOINT,
      action: "update",
      paths: ["source_ref"],
      payload: { changes: [{ path: "source_ref", value: "E312" }] },
    },
  ]);
  return { ...config, head: { ...config.head, revision: 6 } };
}

type Sent = Readonly<{ url: string; body: unknown }>;
async function render(
  props: Partial<{ canStage: boolean; endpoint: ReturnType<typeof endpoint> }> = {},
  answers: Partial<{ config: unknown; preview: unknown }> = {},
  mission = "m-1",
) {
  const sent: Sent[] = [];
  vi.stubGlobal("fetch", (url: string, init?: RequestInit) => {
    if (typeof init?.body === "string") sent.push({ url, body: JSON.parse(init.body) });
    const data = url.endsWith("/stage")
      ? {
          change_set_id: "cs-1",
          change_id: "c-1",
          version: 1,
          staged_count: 1,
          op_count: 1,
          op_limit: 1_000,
          base_revision: 6,
          entity_ids: [ENDPOINT],
        }
      : url.endsWith("/preview")
        ? (answers.preview ?? go)
        : url.endsWith("/config")
          ? (answers.config ?? configWith([]))
          : {};
    return Promise.resolve(new Response(JSON.stringify({ data })));
  });
  const stub = { render: () => null };
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [
      { path: "/sc", name: "setup.spacecraft.one", component: stub },
      { path: "/changes", name: "setup.changes", component: stub },
    ],
  });
  await router.push("/sc");
  const w = mount(ProviderNameForm, {
    props: {
      missionId: missionId(mission),
      spacecraftName: "EARENDIL-312",
      endpoint: props.endpoint ?? endpoint(),
      canStage: props.canStage ?? true,
    },
    global: { plugins: [router] },
    attachTo: document.body,
  });
  await flushPromises();
  return { w, sent };
}
const input = (w: Awaited<ReturnType<typeof render>>["w"]) => w.find("input");
const stageButton = (w: Awaited<ReturnType<typeof render>>["w"]) =>
  w.findAll("button").find((b) => b.text().startsWith("Stage change"));

describe("Provider name for this spacecraft (#1201)", () => {
  it("shows the live name, and says when none is set and what that means", async () => {
    const set = await render({ endpoint: endpoint({ source_ref: "EARENDIL-312-PRV" }) });
    expect(set.w.text()).toContain("Provider name for this spacecraft");
    expect(set.w.text()).toContain("EARENDIL-312-PRV");
    expect(set.w.text()).toContain(
      "Scheduling sends this name to search and book passes for EARENDIL-312.",
    );
    expect(input(set.w).element.value).toBe("EARENDIL-312-PRV");
    set.w.unmount();

    const unset = await render({}, {}, "m-unset");
    expect(unset.w.text()).toContain("Not set");
    expect(unset.w.text()).toContain("Bookings for EARENDIL-312 are refused until it is.");
    unset.w.unmount();
  });

  it("shows a staged name with who staged it, when, and the revision it applies with", async () => {
    const { w } = await render(
      { endpoint: endpoint({ source_ref: "OLD-312" }) },
      { config: stagedConfig() },
      "m-staged",
    );
    const status = w.find('[role="status"]');
    expect(status.text()).toContain("E312");
    expect(status.text()).toContain("Staged · applies with r7");
    expect(status.text()).toContain("Staged by Mira K. at 11-16 21:00Z");
    expect(status.findAll("a").some((a) => a.text() === "Open change set")).toBe(true);
    expect(w.text()).toContain("OLD-312");
    expect(input(w).element.value).toBe("E312");
    w.unmount();
  });

  it("is disabled, with why in words, until a route or the telemetry app creates the endpoint", async () => {
    const { w, sent } = await render({ endpoint: endpoint({ exists: false }) }, {}, "m-none");
    expect(w.text()).toContain(
      "Can't be set yet: no route or telemetry app has created EARENDIL-312's source endpoint. Add a route above, then set the provider name here.",
    );
    const field = input(w);
    expect(field.attributes("disabled")).toBeDefined();
    const reason = w.find("#provider-name-reason");
    expect(field.attributes("aria-describedby")).toContain("provider-name-reason");
    expect(reason.exists()).toBe(true);
    expect(stageButton(w)?.attributes("aria-disabled")).toBe("true");
    await w.find("form").trigger("submit");
    await flushPromises();
    expect(sent).toEqual([]);
    w.unmount();
  });

  it("stages exactly the source_endpoint update on the managed endpoint, after a dry run", async () => {
    const { w, sent } = await render({}, {}, "m-stage");
    await input(w).setValue("  EARENDIL-312-PRV  ");
    await w.find("form").trigger("submit");
    await flushPromises();
    const op = {
      kind: "source_endpoint",
      action: "update",
      entity_id: ENDPOINT,
      changes: [{ path: "source_ref", value: "EARENDIL-312-PRV" }],
    };
    expect(sent.map((s) => s.url.split("/").slice(-2).join("/"))).toEqual([
      "config/preview",
      "config/stage",
    ]);
    expect(sent.map((s) => s.body)).toEqual([
      { ops: [op] },
      {
        summary: "EARENDIL-312 · set provider name to “EARENDIL-312-PRV”",
        source: { surface: "spacecraft" },
        ops: [op],
      },
    ]);
    w.unmount();
  });

  it("puts a taken name on the field and stages nothing (source_ref_taken at preview)", async () => {
    const { w, sent } = await render({}, { preview: taken }, "m-taken");
    await input(w).setValue("relay-rx");
    await w.find("form").trigger("submit");
    await flushPromises();
    expect(sent.map((s) => s.url.split("/").pop())).toEqual(["preview"]);
    expect(input(w).attributes("aria-invalid")).toBe("true");
    expect(w.text()).toContain(
      "Another source endpoint of EARENDIL-312 already uses this provider name. Use another name.",
    );
    // The edit clears it.
    await input(w).setValue("relay-rx-2");
    expect(input(w).attributes("aria-invalid")).toBeUndefined();
    w.unmount();
  });

  it("a blank name is a field error; nothing is sent", async () => {
    const { w, sent } = await render(
      { endpoint: endpoint({ source_ref: "OLD-312" }) },
      {},
      "m-blank",
    );
    await input(w).setValue("   ");
    await w.find("form").trigger("submit");
    await flushPromises();
    expect(sent).toEqual([]);
    expect(w.text()).toContain("Enter the provider's name for this spacecraft.");
    w.unmount();
  });

  it("someone who can't stage sees the names, not the form", async () => {
    const { w } = await render(
      { canStage: false, endpoint: endpoint({ source_ref: "OLD-312" }) },
      {},
      "m-view",
    );
    expect(w.text()).toContain("OLD-312");
    expect(w.find("form").exists()).toBe(false);
    w.unmount();
  });
});
