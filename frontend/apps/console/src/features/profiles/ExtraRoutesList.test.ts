import { mount } from "@vue/test-utils";
import { describe, expect, it } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { decoders, scid, spacecraftId } from "@/api/index.ts";
import ExtraRoutesList from "./ExtraRoutesList.vue";
import { extraRouteLine } from "./overrides.ts";

const inu = { id: "gs-1", code: "INU", name: "Inuvik" };
const sc = spacecraftId("sc-1");

describe("U79 P3 extra-route rows", () => {
  it("words a route by station name and its legs", () => {
    expect(
      extraRouteLine({ station: inu, legs: [{ direction: "downlink", role: "primary" }] }),
    ).toBe("Extra route via Inuvik · downlink primary");
    expect(
      extraRouteLine({
        station: { code: "INU", name: null },
        legs: [
          { direction: "downlink", role: "primary" },
          { direction: "uplink", role: "candidate" },
        ],
      }),
    ).toBe("Extra route via INU · downlink primary, uplink candidate");
    expect(extraRouteLine({ station: null, legs: [] })).toBe("Extra route via a removed station");
  });

  it("lists each route under its spacecraft, linking to that spacecraft's routing, with no actions", async () => {
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [
        {
          path: "/spacecraft/:spacecraftId",
          name: "setup.spacecraft.one",
          component: { render: () => null },
        },
      ],
    });
    const w = mount(ExtraRoutesList, {
      props: {
        routes: [
          {
            spacecraft: { id: sc, name: "EARENDIL-389", scid: null },
            route_id: "route-1",
            name: "INU · EARENDIL-389",
            station: inu,
            legs: [{ direction: "downlink", role: "primary" }],
          },
        ],
      },
      global: { plugins: [router] },
    });
    const link = w.get("a");
    expect(link.text()).toBe("EARENDIL-389");
    expect(link.attributes("href")).toBe("/spacecraft/sc-1");
    expect(w.text()).toContain("Extra route via Inuvik · downlink primary");
    expect(w.findAll("button")).toHaveLength(0);
  });

  it("names a spacecraft the server sends without a name 'Unknown spacecraft', still linked by id", () => {
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [
        {
          path: "/spacecraft/:spacecraftId",
          name: "setup.spacecraft.one",
          component: { render: () => null },
        },
      ],
    });
    const w = mount(ExtraRoutesList, {
      props: {
        routes: [
          {
            spacecraft: { id: sc, name: null, scid: null },
            route_id: "route-2",
            name: "INU · route 2",
            station: inu,
            legs: [{ direction: "uplink", role: "primary" }],
          },
        ],
      },
      global: { plugins: [router] },
    });
    const link = w.get("a");
    expect(link.text()).toBe("Unknown spacecraft");
    expect(link.attributes("href")).toBe("/spacecraft/sc-1");
  });

  it("names the spacecraft with its SCID on the row (QA-2517)", () => {
    const router = createRouter({
      history: createMemoryHistory(),
      routes: [
        {
          path: "/spacecraft/:spacecraftId",
          name: "setup.spacecraft.one",
          component: { render: () => null },
        },
      ],
    });
    const w = mount(ExtraRoutesList, {
      props: {
        routes: [
          {
            spacecraft: { id: sc, name: "EARENDIL-312", scid: scid(312) },
            route_id: "route-3",
            name: "INU · route 3",
            station: inu,
            legs: [{ direction: "uplink", role: "primary" }],
          },
        ],
      },
      global: { plugins: [router] },
    });
    expect(w.get("a").text()).toBe("EARENDIL-312 · SCID 312");
  });
});

// QA-2416 (R133): a profile's extra routes grow with its spacecraft and the server sends them all.
describe("extra routes the reader cut", () => {
  it("says the first 1 of 4 extra routes under the list", () => {
    const route = {
      spacecraft: { id: sc, name: "EARENDIL-389", scid: null },
      route_id: "route-1",
      name: "INU · EARENDIL-389",
      station: inu,
      legs: [],
    };
    const w = mount(ExtraRoutesList, {
      props: { routes: decoders.withOmitted([route], 3) },
      global: { stubs: { RouterLink: true } },
    });
    expect(w.text()).toContain("Showing the first 1 of 4 extra routes.");
  });
});
