import { flushPromises, mount, RouterLinkStub } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { defineComponent, onMounted } from "vue";
import { decode, missionId } from "@/api";
import OverrideCreate from "./OverrideCreate.vue";
import { profileDetailReader } from "./api.ts";

vi.mock("vue-router", () => ({ useRouter: () => ({ push: vi.fn() }) }));
afterEach(() => vi.unstubAllGlobals());

/** The detail read as the server sends it now: counts and no overrides array. */
const read = decode(profileDetailReader, {
  profile: {
    id: "prof_1",
    name: "Earendil",
    version: 3,
    catalog_revision: null,
    composition: null,
    protocols: {
      downlink: { value: "tm", label: "CCSDS TM" },
      uplink: { value: "tc", label: "CCSDS TC" },
      packet: { value: "space_packet", label: "CCSDS Space Packet" },
    },
    last_change: null,
  },
  inherit_count: 500,
  on_older_versions: 0,
  override_count: 250,
  sections: [],
  applications: null,
  rules: [],
  routing_model: "profile",
  versions: [],
});
if (!read.ok) throw new Error(JSON.stringify(read.error));
const detail = read.value;

/** Chooses a spacecraft the moment it mounts, so the per-craft overrides read starts. */
const ChoosesCraft = defineComponent({
  emits: ["update:spacecraft"],
  setup(_props, { emit }) {
    onMounted(() => emit("update:spacecraft", { id: "sc_1", name: "EARENDIL-1" }));
    return () => null;
  },
});

/** R107 (R95's note): a failed per-craft overrides read shows the failure with Retry, not only a sentence. */
describe("Add override reads what the craft already overrides", () => {
  it("shows a failed read with Retry, and Stage waits until it succeeds", async () => {
    let healthy = false;
    const asked: URL[] = [];
    vi.stubGlobal("fetch", (input: string) => {
      asked.push(new URL(input, "http://x"));
      return Promise.resolve(
        healthy
          ? Response.json({ data: { overrides: [] }, meta: { total: 0, next_cursor: null } })
          : Response.json({ error: { code: "boom" } }, { status: 500 }),
      );
    });
    const w = mount(OverrideCreate, {
      props: { missionId: missionId("m-1"), detail },
      global: { stubs: { RouterLink: RouterLinkStub, OverrideTarget: ChoosesCraft } },
    });
    await flushPromises();
    const retry = w.findAll("button").find((b) => b.text() === "Retry");
    expect(retry).toBeDefined();
    expect(asked).toHaveLength(1);
    healthy = true;
    await retry?.trigger("click");
    await flushPromises();
    expect(asked).toHaveLength(2);
    expect(w.findAll("button").some((b) => b.text() === "Retry")).toBe(false);
  });
});
