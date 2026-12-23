import { describe, expect, it } from "vite-plus/test";
import { decode } from "@/api/index.ts";
import { actionQueueReader } from "./actionQueue.ts";

/** Per-item `actions` (S4): what the item's source accepts, as the wire sends it. */
const item = (overrides: Record<string, unknown>) => ({
  id: "stale:plane:none",
  priority: 2,
  kind: "stale",
  state: "stale",
  source: null,
  acknowledged: null,
  since: null,
  due_at: null,
  count: 0,
  member_count: 0,
  spacecraft: [],
  point: null,
  condition: null,
  plane: null,
  command: null,
  outcome: null,
  command_requests: [],
  finding: null,
  ...overrides,
});
const body = (items: unknown[]) => ({
  observed_at: "2026-11-08T02:41:17Z",
  counts: { p1: 0, p2: 1, p3: 0, spacecraft_p1: 0 },
  items,
});

describe("action queue item actions", () => {
  it("reads the actions an item's source accepts", () => {
    const r = decode(
      actionQueueReader,
      body([item({ actions: ["acknowledge", "resolve", "retry"] })]),
    );
    expect(r.ok && r.value.items[0]?.actions).toEqual(["acknowledge", "resolve", "retry"]);
  });

  it("reads an item with none, and an older server that sends no actions at all", () => {
    const none = decode(actionQueueReader, body([item({ actions: [] })]));
    expect(none.ok && none.value.items[0]?.actions).toEqual([]);

    const absent = decode(actionQueueReader, body([item({})]));
    expect(absent.ok && absent.value.items[0]?.actions).toBeUndefined();
  });

  it("keeps an action this console doesn't know as unknown, so the item still shows", () => {
    const r = decode(actionQueueReader, body([item({ actions: ["approve"] })]));
    expect(r.ok && r.value.items).toHaveLength(1);
    expect(r.ok && r.value.unshown).toEqual([]);
  });
});
