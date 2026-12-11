import type { MissionId } from "@/api/index.ts";
import { request } from "@/api/index.ts";
import { passReader } from "./passes.ts";
import { type ContactAction } from "../contactEnd.ts";

/** POST …/passes/:id/cancel-contact or …/end-contact {reason} → the pass row. */
export function stopContact(
  missionId: MissionId,
  passId: string,
  action: ContactAction,
  reason: string,
) {
  return request(
    `/missions/${encodeURIComponent(missionId)}/passes/${encodeURIComponent(passId)}/${action === "cancel" ? "cancel-contact" : "end-contact"}`,
    passReader,
    { method: "POST", body: { reason } },
  );
}
