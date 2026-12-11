import { formatHourMinute } from "@/ui";
import type { MissionId } from "@/api/index.ts";
import { request } from "@/api/index.ts";
import { recovered, type RecoverOutcome, recoverErrorWords } from "../readiness.ts";

/** `Recover uplink` (U33): re-runs the automatic recovery; audited and safe to repeat, so no confirm. */
export async function recoverUplink(missionId: MissionId, passId: string): Promise<RecoverOutcome> {
  const r = await request(
    `/missions/${encodeURIComponent(missionId)}/passes/${encodeURIComponent(passId)}/recover-uplink`,
    recovered,
    { method: "POST" },
  );
  if (r.ok)
    return r.value.state === "ready"
      ? {
          tone: "nominal",
          text: `Uplink recovered${r.value.ready_at ? ` · ready at ${formatHourMinute(r.value.ready_at)}` : ""}.`,
        }
      : { tone: "info", text: "Qualifying now." };
  return recoverErrorWords(r.error);
}
