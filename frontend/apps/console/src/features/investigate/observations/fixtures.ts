import { scid, spacecraftId } from "@/api/index.ts";
import type { Observation } from "./api.ts";

/** A raw observation row for tests (#695): canonical, 19 s after generation, rev 3. */
export const observation = (over: Partial<Observation> = {}): Observation => ({
  sample_id: "smp_1",
  spacecraft: { id: spacecraftId("sc-1"), name: "EARENDIL-002", scid: scid(2) },
  observed_at: "2026-12-01T10:00:00.000Z",
  generation_time: "2026-12-01T10:00:00.000Z",
  receipt_time: "2026-12-01T10:00:19.000Z",
  receipt_delay_ms: 19_000,
  raw_value: { state: "ready", text: "1234", format: "json" },
  engineering_value: { state: "ready", text: "23.4", format: "json" },
  quality: "good",
  validity: "canonical",
  revision: 3,
  effective: "canonical",
  packet_id: "pkt_1",
  evidence_id: "ev_1",
  source_endpoint: { id: "ep_1", label: "Fairbanks downlink" },
  realm: "flight",
  ...over,
});
