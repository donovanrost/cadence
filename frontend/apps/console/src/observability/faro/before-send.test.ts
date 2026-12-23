import { TransportItemType, type TransportItem } from "@grafana/faro-web-sdk";
import { describe, expect, it } from "vite-plus/test";
import { createBeforeSend, VIRTUAL_ORIGIN } from "./before-send.ts";

const beforeSend = createBeforeSend({
  slugs: () => ({ org: "acme-space", mission: "starfall" }),
  pagePattern: () => "/:org/:mission/fleet",
});

const UUID = "3f2b8c1e-9d4a-4e7b-8c11-0a1b2c3d4e5f";

function item(type: string, payload: unknown): TransportItem {
  // The tests build items by hand; the SDK builds the real ones.
  return {
    type,
    payload,
    meta: {
      user: { email: "a@b.co" },
      page: { id: "p", url: "http://127.0.0.1:11010/console/acme-space/starfall/fleet?x=1" },
      session: { id: "s" },
    },
  } as TransportItem;
}

function payloadOf<T>(sent: TransportItem | null): T {
  if (sent === null) throw new Error("the item was dropped");
  return sent.payload as T;
}

function text(sent: TransportItem | null): string {
  return JSON.stringify(sent);
}

describe("beforeSend", () => {
  it("drops an item it cannot classify", () => {
    expect(beforeSend(item("user-action", {}))).toBeNull();
    expect(beforeSend(item(TransportItemType.LOG, null))).toBeNull();
  });

  it("removes the user and rewrites the page URL to the route pattern", () => {
    const sent = beforeSend(item(TransportItemType.EVENT, { name: "view_changed" }));
    expect(sent?.meta.user).toBeUndefined();
    expect(sent?.meta.page?.url).toBe(`${VIRTUAL_ORIGIN}/:org/:mission/fleet`);
    expect(sent?.meta.session?.id).toBe("s");
  });

  it("moves production frames to the virtual origin and leaves dev frames alone", () => {
    const sent = beforeSend(
      item(TransportItemType.EXCEPTION, {
        type: "Error",
        value: "boom",
        stacktrace: {
          frames: [
            {
              filename: "http://127.0.0.1:11010/console/assets/index-abc123.js",
              lineno: 1,
              colno: 48211,
            },
            { filename: "http://127.0.0.1:11210/console/src/App.vue?t=99", lineno: 5, colno: 2 },
          ],
        },
      }),
    );
    const { frames } = payloadOf<{ stacktrace: { frames: { filename: string }[] } }>(
      sent,
    ).stacktrace;
    expect(frames[0]?.filename).toBe(`${VIRTUAL_ORIGIN}/console/assets/index-abc123.js`);
    expect(frames[1]?.filename).toBe("http://127.0.0.1:11210/console/src/App.vue");
  });

  it("scrubs ids, emails, slugs and query strings from an exception", () => {
    const sent = beforeSend(
      item(TransportItemType.EXCEPTION, {
        type: "Error",
        value: `Failed GET /api/v1/acme-space/starfall/x?q=secret for ${UUID} (bob@example.com) 0123456789abcdef`,
        context: { route: "ops.fleet", source: "vue" },
      }),
    );
    const out = text(sent);
    expect(out).not.toContain(UUID);
    expect(out).not.toContain("bob@example.com");
    expect(out).not.toContain("acme-space");
    expect(out).not.toContain("starfall");
    expect(out).not.toContain("secret");
    expect(out).not.toContain("0123456789abcdef");
    expect(out).toContain("<org>");
    expect(out).toContain("ops.fleet");
  });

  it("truncates a long message", () => {
    const sent = beforeSend(
      item(TransportItemType.EXCEPTION, { type: "Error", value: "x ".repeat(400) }),
    );
    expect(payloadOf<{ value: string }>(sent).value.length).toBeLessThanOrEqual(301);
  });

  it("keeps trace ids, span ids and opaque ids in a trace, but not queries or slugs", () => {
    const traceId = "0123456789abcdef0123456789abcdef";
    const sent = beforeSend(
      item(TransportItemType.TRACE, {
        resourceSpans: [
          {
            scopeSpans: [
              {
                spans: [
                  {
                    traceId,
                    spanId: "0123456789abcdef",
                    name: "HTTP GET",
                    attributes: [
                      {
                        key: "http.url",
                        value: {
                          stringValue: `http://127.0.0.1:11010/api/v1/acme-space/spacecraft/${UUID}?search=zed`,
                        },
                      },
                    ],
                  },
                ],
              },
            ],
          },
        ],
      }),
    );
    const out = text(sent);
    expect(out).toContain(traceId);
    expect(out).toContain('0123456789abcdef"');
    expect(out).toContain(UUID);
    expect(out).not.toContain("zed");
    expect(out).not.toContain("acme-space");
  });

  it("passes a measurement's numbers and closed vocabulary through", () => {
    const sent = beforeSend(
      item(TransportItemType.MEASUREMENT, {
        type: "screen_ready",
        values: { ready_ms: 812, remotes: 3 },
        context: { view: "ops.fleet", state: "nominal", class: "ops", cold: "true" },
      }),
    );
    expect(sent?.payload).toEqual({
      type: "screen_ready",
      values: { ready_ms: 812, remotes: 3 },
      context: { view: "ops.fleet", state: "nominal", class: "ops", cold: "true" },
    });
  });
});
