import { flushPromises, mount } from "@vue/test-utils";
import { computed } from "vue";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { missionId } from "@/api/index.ts";
import { groupOf } from "../groups/fixtures.ts";
import { fetchGroupBriefs } from "../groups/api/index.ts";
import RequestBrief from "./RequestBrief.vue";
import ValueChanges from "./ValueChanges.vue";

vi.mock("@/shell/index.ts", async (original) => ({
  ...(await original<typeof import("@/shell/index.ts")>()),
  useMissionScope: () => computed(() => ({ mission: { id: missionId("m-1"), name: "EARENDIL" } })),
}));

/**
 * rule 7 (500 spacecraft is the floor): the A1 values and the A3 bytes of a group are one request
 * each, whatever the number of targets and stacked commands; a failure shows and retries.
 */
const targetsOf = (n: number) =>
  Array.from({ length: n }, (_, i) => ({
    index: i,
    spacecraft_id: `sc-${i}`,
    name: `SC-${i}`,
    scid: 100 + i,
    stage: "awaiting_go",
    members: [0, 1].map((position) => ({
      position,
      target_index: i,
      request_id: `req-${i}-${position}`,
      command_id: `cmd-${position}`,
      command_name: `CMD_${position}`,
      stage: "awaiting_go",
      end_reason: null,
      verify_by: null,
      occurred_at: null,
    })),
    placement: { plane: i % 4, slot: i + 1, phase_deg: null },
    last_event_at: null,
    blocked: null,
    withdrawn_after_go: null,
  }));
const command = (position: number, args: string) => ({
  position,
  command_id: `cmd-${position}`,
  name: `CMD_${position}`,
  significance: "routine",
  critical: false,
  hazardous: false,
  argument_values_json: args,
});
const group = (n: number) =>
  groupOf({
    target_count: n,
    member_count: n * 2,
    command_count: 2,
    targets: targetsOf(n),
    commands: [command(0, '{"mode":3}'), command(1, '{"delay":10}')],
  });

const briefOf = (sc: string, argument: string) => ({
  command_request_id: `r-${sc}-${argument}`,
  spacecraft_id: sc,
  arguments: [
    {
      name: argument,
      value_json: "3",
      current: { point: "/HK/x", value_json: "1", at: null, reason: null },
      current_basis: "state_effect",
    },
  ],
  prior_requests: [],
});
const briefsBody = (n: number) => ({
  positions: [
    { position: 0, briefs: Array.from({ length: n }, (_, i) => briefOf(`sc-${i}`, "mode")) },
    { position: 1, briefs: Array.from({ length: n }, (_, i) => briefOf(`sc-${i}`, "delay")) },
  ],
});
const ok = (data: unknown) =>
  new Response(JSON.stringify({ data, meta: { total: 3, next_cursor: null } }), {
    status: 200,
    headers: { "content-type": "application/json" },
  });
const failure = () =>
  new Response(JSON.stringify({ error: { code: "internal_error", message: "boom" } }), {
    status: 500,
    headers: { "content-type": "application/json" },
  });

afterEach(() => {
  vi.unstubAllGlobals();
  document.body.innerHTML = "";
});

describe("fetchGroupBriefs", () => {
  it("asks for the first targets at the positions in one read, and keys the briefs by position", async () => {
    const fetchMock = vi.fn().mockResolvedValue(ok(briefsBody(2)));
    vi.stubGlobal("fetch", fetchMock);
    const r = await fetchGroupBriefs(missionId("m-1"), "grp-1", [0, 1]);
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(String(fetchMock.mock.calls[0]?.[0])).toContain(
      "/missions/m-1/command-groups/grp-1/briefs?limit=40&positions=0%2C1",
    );
    expect(r.ok && [...r.value.keys()]).toEqual([0, 1]);
    expect(r.ok && r.value.get(1)?.length).toBe(2);
  });
});

describe("ValueChanges", () => {
  it("reads every target's and position's brief in one request", async () => {
    const fetchMock = vi.fn().mockResolvedValue(ok(briefsBody(3)));
    vi.stubGlobal("fetch", fetchMock);
    const w = mount(ValueChanges, { props: { group: group(3) } });
    await flushPromises();
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(w.text()).toContain("CMD_0");
    expect(w.text()).toContain("CMD_1");
    expect(w.text()).toContain("mode");
    w.unmount();
  });

  it("shows a failed read and retries it", async () => {
    const fetchMock = vi
      .fn()
      .mockResolvedValueOnce(failure())
      .mockResolvedValue(ok(briefsBody(3)));
    vi.stubGlobal("fetch", fetchMock);
    const w = mount(ValueChanges, { props: { group: group(3) } });
    await flushPromises();
    const retry = w.findAll("button").find((b) => b.text() === "Retry");
    expect(retry).toBeDefined();
    await retry?.trigger("click");
    await flushPromises();
    expect(fetchMock).toHaveBeenCalledTimes(2);
    expect(w.text()).not.toContain("Retry");
    expect(w.text()).toContain("CMD_0");
    w.unmount();
  });
});

describe("RequestBrief", () => {
  const encodings = {
    encodings: [0, 1].map((position) => ({
      position,
      command_request_id: `req-0-${position}`,
      outcome: "encoded",
      size_bytes: 3,
      hex: "0A0007",
      reason: null,
      detail: null,
    })),
  };
  const mountBrief = () =>
    mount(RequestBrief, {
      props: { group: group(3), nameOf: () => "Mira K." },
      global: { stubs: { ValueChanges: true } },
    });

  it("reads the bytes of every stacked command in one request", async () => {
    const fetchMock = vi.fn().mockResolvedValue(ok(encodings));
    vi.stubGlobal("fetch", fetchMock);
    const w = mountBrief();
    await flushPromises();
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(String(fetchMock.mock.calls[0]?.[0])).toContain("/command-groups/grp-1/encodings");
    expect(w.text()).toContain("0A 00 07 · 3 bytes");
    w.unmount();
  });

  it("shows a failed read and retries it", async () => {
    const fetchMock = vi.fn().mockResolvedValueOnce(failure()).mockResolvedValue(ok(encodings));
    vi.stubGlobal("fetch", fetchMock);
    const w = mountBrief();
    await flushPromises();
    expect(w.text()).toContain("Couldn't read the payload bytes");
    await w
      .findAll("button")
      .find((b) => b.text() === "Retry")
      ?.trigger("click");
    await flushPromises();
    expect(fetchMock).toHaveBeenCalledTimes(2);
    expect(w.text()).toContain("0A 00 07 · 3 bytes");
    w.unmount();
  });
});
