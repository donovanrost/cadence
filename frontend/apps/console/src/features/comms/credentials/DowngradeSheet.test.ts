import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { h, ref } from "vue";
import { missionId } from "@/api";
import DowngradeSheet from "./DowngradeSheet.vue";

afterEach(() => {
  vi.unstubAllGlobals();
  changed.length = 0;
});

const OPTIONS = "/api/v1/missions/m-1/config/kinds/transport/provider-options";
const DOWNGRADE = "/api/v1/missions/m-1/providers/prov_n/delivery-credentials/tr_1/downgrade";
const choice = (id: string, auth: string, ready = true) => ({
  id,
  version: 3,
  name: id,
  egress_addresses_ready: ready,
  delivery_auth: auth,
});
const options = {
  providers: [],
  services: [],
  deliveries: [
    choice("tls_feed", "mtls"),
    choice("plain_ok", "plaintext"),
    choice("plain_no", "plaintext", false),
  ],
  preview: null,
  errors: [],
};

function stub(downgrade: { status: number; body: unknown }) {
  const calls: { url: string; body: unknown }[] = [];
  vi.stubGlobal(
    "fetch",
    vi.fn((url: string, init?: RequestInit) => {
      const body: unknown = typeof init?.body === "string" ? JSON.parse(init.body) : undefined;
      calls.push({ url, body });
      const answer = url.startsWith(OPTIONS) ? { status: 200, body: { data: options } } : downgrade;
      return Promise.resolve(new Response(JSON.stringify(answer.body), { status: answer.status }));
    }),
  );
  return calls;
}

async function openSheet() {
  const sheet = ref<{ open: () => void } | null>(null);
  const w = mount(
    {
      render: () =>
        h(DowngradeSheet, {
          ref: sheet,
          credentialKey: { missionId: missionId("m-1"), providerId: "prov_n", transportId: "tr_1" },
          transportName: "Northlight S-band",
          transportVersion: 4,
          serviceProfileId: "svc_s",
          onChanged: () => changed.push(1),
        }),
    },
    { attachTo: document.body },
  );
  sheet.value?.open();
  await flushPromises();
  return w;
}
const changed: number[] = [];

describe("DowngradeSheet (#1105, #1257)", () => {
  it("lists only plaintext profiles, one without egress addresses disabled with why", async () => {
    const calls = stub({ status: 200, body: { data: { version: 5, delivery_auth: "plaintext" } } });
    const w = await openSheet();
    expect(calls[0]?.url).toBe(`${OPTIONS}?provider_id=prov_n&service_profile_id=svc_s`);
    const opts = w
      .findAll("select")[0]
      ?.findAll("option")
      .filter((o) => o.attributes("value"))
      .map((o) => [o.text(), o.attributes("disabled") !== undefined]);
    expect(opts).toEqual([
      ["plain_ok", false],
      ["plain_no (the provider hasn't given the addresses it connects from)", true],
    ]);
    w.unmount();
  });

  it("sends the transport's version, the chosen profile and the reason, then says it changed", async () => {
    const calls = stub({ status: 200, body: { data: { version: 5, delivery_auth: "plaintext" } } });
    const w = await openSheet();
    await w.findAll("select")[0]?.setValue("plain_ok");
    await w
      .findAll("button")
      .find((b) => b.text() === "Downgrade to plaintext")
      ?.trigger("click");
    await flushPromises();
    expect(calls.find((c) => c.url === DOWNGRADE)?.body).toEqual({
      expected_version: 4,
      delivery_profile_ref: { id: "plain_ok", version: 3 },
      reason: "provider_compatibility",
    });
    expect(changed).toHaveLength(1);
    w.unmount();
  });

  it("words the address check refusal and stays open", async () => {
    stub({
      status: 422,
      body: {
        error: {
          code: "invalid_params",
          message: "x",
          details: { reason: "delivery_auth_downgrade_required" },
        },
      },
    });
    const w = await openSheet();
    await w.findAll("select")[0]?.setValue("plain_ok");
    await w
      .findAll("button")
      .find((b) => b.text() === "Downgrade to plaintext")
      ?.trigger("click");
    await flushPromises();
    expect(w.text()).toContain(
      "That delivery profile can't replace mutual TLS: it doesn't give valid addresses the provider connects from.",
    );
    expect(changed).toHaveLength(0);
    w.unmount();
  });
});
