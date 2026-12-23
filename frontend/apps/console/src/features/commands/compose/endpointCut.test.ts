import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { decode, decoders } from "@/api/index.ts";
import { targetEndpointsReader } from "../groups/api/index.ts";
import EndpointCell from "./EndpointCell.vue";

// QA-2416 (R133): the source endpoints offered for a target are cut at 50 with no server bound
// (command_endpoints.ex lists every endpoint of the spacecraft); the select says so as its last option.
const endpoints = (n: number) =>
  Array.from({ length: n }, (_, i) => ({
    id: `e${i}`,
    name: `Endpoint ${i}`,
    scid: null,
    managed: false,
  }));
const info = (n: number) => {
  const r = decode(targetEndpointsReader, {
    spacecraft_id: "sc1",
    resolved_source_endpoint_id: null,
    failure: null,
    routes: [],
    endpoints: endpoints(n),
  });
  if (!r.ok) throw new Error(r.error.message);
  return r.value;
};

describe("a target with more source endpoints than the console lists", () => {
  it("ends the select with an option that says first 50 of 53, and cannot be chosen", () => {
    const read = info(53);
    expect(decoders.omittedOf(read.endpoints)).toBe(3);
    const w = mount(EndpointCell, {
      props: { name: "EARENDIL-1", info: read, override: undefined, via: null },
    });
    const last = w.findAll("option").at(-1);
    expect(last?.text()).toBe("First 50 of 53 endpoints.");
    expect(last?.attributes("disabled")).toBeDefined();
  });

  it("adds nothing for a whole list", () => {
    const w = mount(EndpointCell, {
      props: { name: "EARENDIL-1", info: info(3), override: undefined, via: null },
    });
    expect(w.findAll("option")).toHaveLength(4);
  });
});
