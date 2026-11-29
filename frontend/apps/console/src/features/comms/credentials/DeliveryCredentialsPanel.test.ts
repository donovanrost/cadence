import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { createMemoryHistory, createRouter } from "vue-router";
import { missionId } from "@/api";
import DeliveryCredentialsPanel from "./DeliveryCredentialsPanel.vue";

afterEach(() => vi.unstubAllGlobals());

const BASE = "/api/v1/missions/m-1/providers/prov_n/delivery-credentials/tr_1";
const CSR = "-----BEGIN CERTIFICATE REQUEST-----\nMIIB\n-----END CERTIFICATE REQUEST-----";
/**
 * PEM-shaped fixtures for checkCsr's private-key refusal. They carry no key material (the body is
 * one placeholder line); they're assembled from a label at run time so no source line is a
 * private-key block, which the repository's secret scan rejects in every commit.
 */
const pem = (label: string, body = "x") =>
  `-----BEGIN ${label}-----\n${body}\n-----END ${label}-----`;
const KEY = pem("EC PRIVATE KEY");
const later = (days: number) => new Date(Date.now() + days * 86_400_000).toISOString();

const credential = (over: Record<string, unknown> = {}) => ({
  credential_ref: "delivery_credential:abc",
  provider_binding_id: "tr_1",
  retired_at: null,
  generations: [
    {
      generation: 2,
      fingerprint: "b".repeat(64),
      state: "current",
      expires_at: later(25),
      overlap_ends_at: null,
      revoked_at: null,
      within_acceptance_window: true,
    },
    {
      generation: 1,
      fingerprint: "a".repeat(64),
      state: "previous",
      expires_at: later(5),
      overlap_ends_at: later(1),
      revoked_at: null,
      within_acceptance_window: true,
    },
  ],
  ...over,
});

type Answer = { status: number; body: unknown };
const MANAGE = { permissions: ["delivery_credentials.manage"] };
const READ_ONLY = { permissions: [] };
const read = (data: unknown, meta = MANAGE): Answer => ({ status: 200, body: { data, meta } });
const json = (a: Answer) =>
  Promise.resolve(new Response(JSON.stringify(a.body), { status: a.status }));
const err = (status: number, code: string, details?: unknown) => ({
  status,
  body: { error: { code, message: code, ...(details ? { details } : {}) } },
});

/** Answers by method and path; records every call. */
function stub(answers: Readonly<Record<string, Answer[]>>) {
  const calls: { method: string; url: string; body: unknown }[] = [];
  const left = Object.fromEntries(Object.entries(answers).map(([k, v]) => [k, [...v]]));
  vi.stubGlobal(
    "fetch",
    vi.fn((url: string, init?: RequestInit) => {
      const method = init?.method ?? "GET";
      const body: unknown = typeof init?.body === "string" ? JSON.parse(init.body) : undefined;
      calls.push({ method, url, body });
      const k = `${method} ${url}`;
      const queue = left[k] ?? [];
      const a = queue.length > 1 ? queue.shift() : queue[0];
      return a ? json(a) : json(err(500, "unexpected"));
    }),
  );
  return calls;
}

async function mountPanel(deliveryAuth: "mtls" | "plaintext" = "mtls") {
  const router = createRouter({
    history: createMemoryHistory(),
    routes: [{ path: "/", component: { template: "<div />" } }],
  });
  const w = mount(DeliveryCredentialsPanel, {
    attachTo: document.body,
    props: {
      missionId: missionId("m-1"),
      providerId: "prov_n",
      transportId: "tr_1",
      transportName: "Northlight S-band",
      transportVersion: 4,
      deliveryAuth,
      serviceProfileId: "svc_s",
    },
    global: { plugins: [router] },
  });
  await flushPromises();
  return w;
}
type Mounted = Awaited<ReturnType<typeof mountPanel>>;
const button = (w: Mounted, text: string) => w.findAll("button").find((b) => b.text() === text);
/** A sheet's own button; a disabled one's text carries its reason after the label. */
const sheetButton = (w: Mounted, text: string) =>
  w
    .findAll("dialog")[0]
    ?.findAll("button")
    .find((b) => b.text().startsWith(text));
const menuItems = async (w: Mounted) => {
  await w.get("button[aria-label='More delivery credential actions']").trigger("click");
  return w.findAll("[role=menuitem]").map((m) => m.text());
};

describe("DeliveryCredentialsPanel (#1105, #1257 shapes)", () => {
  it("offers Issue when none is issued and the viewer may manage", async () => {
    stub({ [`GET ${BASE}`]: [read(null)] });
    const w = await mountPanel();
    expect(w.text()).toContain("No client certificate yet");
    expect(button(w, "Issue certificate…")).toBeTruthy();
    w.unmount();
  });

  it("shows an operator the read only, with no write affordance", async () => {
    stub({ [`GET ${BASE}`]: [read(credential(), READ_ONLY)] });
    const w = await mountPanel();
    expect(w.text()).toContain(
      "Only an organization admin can change this transport's delivery credentials.",
    );
    expect(w.findAll("tbody tr")).toHaveLength(2);
    expect(button(w, "Rotate…")).toBeUndefined();
    expect(w.find("button[aria-label='More delivery credential actions']").exists()).toBe(false);
    expect(w.findAll("th").map((t) => t.text())).toEqual(["Certificate", "State", "Expires"]);
    w.unmount();
  });

  it("tells an operator who issues the first certificate", async () => {
    stub({ [`GET ${BASE}`]: [read(null, READ_ONLY)] });
    const w = await mountPanel();
    expect(w.text()).toContain("An organization admin issues one");
    expect(button(w, "Issue certificate…")).toBeUndefined();
    w.unmount();
  });

  it("lists generations newest first with mark + word, fingerprints under Technical details", async () => {
    stub({ [`GET ${BASE}`]: [read(credential())] });
    const w = await mountPanel();
    const rows = w.findAll("tbody tr").map((r) => r.text());
    expect(rows[0]).toContain("Generation 2");
    expect(rows[0]).toContain("In use");
    expect(rows[1]).toMatch(/Still accepted until \d\d-\d\d \d\d:\d\dZ/);
    expect(w.get("tbody").text()).not.toContain("b".repeat(64));
    expect(w.get("details").text()).toContain(`SHA-256 ${"b".repeat(64)}`);
    expect(button(w, "Rotate…")).toBeTruthy();
    w.unmount();
  });

  it("offers Downgrade only while the transport uses mutual TLS", async () => {
    stub({ [`GET ${BASE}`]: [read(credential())] });
    const mtls = await mountPanel("mtls");
    expect(await menuItems(mtls)).toEqual([
      "Downgrade to plaintext…",
      "Retire this transport's credential…",
    ]);
    mtls.unmount();
    const plain = await mountPanel("plaintext");
    expect(await menuItems(plain)).toEqual(["Retire this transport's credential…"]);
    plain.unmount();
  });

  it("offers nothing once the credential is retired", async () => {
    stub({ [`GET ${BASE}`]: [read(credential({ retired_at: "2026-11-30T08:00:00Z" }))] });
    const w = await mountPanel("plaintext");
    expect(w.text()).toContain("This transport's credential was retired at 2026-11-30 08:00:00Z");
    expect(button(w, "Rotate…")).toBeUndefined();
    expect(w.findAll("tbody button")).toHaveLength(0);
    w.unmount();
  });

  it("clears a pasted private key and never sends it; issues from a CSR and shows both certificates", async () => {
    const calls = stub({
      [`GET ${BASE}`]: [read(null), read(credential())],
      [`POST ${BASE}/issue`]: [
        {
          status: 201,
          body: {
            data: {
              credential: credential(),
              certificate_pem: "-----BEGIN CERTIFICATE-----\nLEAF\n-----END CERTIFICATE-----",
              issuer_certificate_pem: "-----BEGIN CERTIFICATE-----\nCA\n-----END CERTIFICATE-----",
            },
          },
        },
      ],
    });
    const w = await mountPanel();
    const area = w.get("textarea");
    await area.setValue(KEY);
    await flushPromises();
    expect((area.element as HTMLTextAreaElement).value).toBe("");
    expect(w.text()).toContain("That's a private key. It was cleared and not sent.");
    expect(sheetButton(w, "Issue certificate")?.attributes("aria-disabled")).toBe("true");

    await area.setValue(CSR);
    await sheetButton(w, "Issue certificate")?.trigger("click");
    await flushPromises();
    const posted = calls.filter((c) => c.method === "POST");
    expect(posted).toEqual([
      {
        method: "POST",
        url: `${BASE}/issue`,
        body: { csr_pem: CSR, reason: "initial_enrollment" },
      },
    ]);
    expect(calls.some((c) => JSON.stringify(c.body ?? "").includes("PRIVATE KEY"))).toBe(false);
    const links = w.findAll("a[download]").map((a) => a.attributes("download"));
    expect(links).toEqual(["client-certificate.pem", "issuer-certificate.pem"]);
    expect(w.text()).toContain("LEAF");
    expect(calls.filter((c) => c.method === "GET")).toHaveLength(2);
    w.unmount();
  });

  it("rotates from the current generation, and re-reads on a version conflict", async () => {
    const calls = stub({
      [`GET ${BASE}`]: [read(credential())],
      [`POST ${BASE}/rotate`]: [err(409, "version_conflict")],
    });
    const w = await mountPanel();
    await w.findAll("dialog")[0]?.get("select").setValue("suspected_compromise");
    expect(w.text()).toContain("This revokes both certificates now accepted");
    await w.get("textarea").setValue(CSR);
    await sheetButton(w, "Rotate")?.trigger("click");
    await flushPromises();
    expect(calls.find((c) => c.method === "POST")?.body).toEqual({
      csr_pem: CSR,
      expected_generation: 2,
      reason: "suspected_compromise",
    });
    expect(w.text()).toContain("The credential changed since you opened it");
    expect(calls.filter((c) => c.method === "GET")).toHaveLength(2);
    w.unmount();
  });
});
