import type { MissionId } from "@/api/index.ts";
import { request } from "@/api/index.ts";
import { passReader } from "./passes.ts";
import { type ReleaseOutcome, releaseErrorWords } from "../release.ts";

export async function releasePass(
  missionId: MissionId,
  passId: string,
  expectedRevision: number,
  provider: string,
  bookedBy: string | null = null,
): Promise<ReleaseOutcome> {
  const r = await request(
    `/missions/${encodeURIComponent(missionId)}/passes/${encodeURIComponent(passId)}/release`,
    passReader,
    { method: "POST", body: { expected_provider_revision: expectedRevision } },
  );
  if (r.ok)
    return {
      tone: "info",
      text:
        // ux (U20): say what the server knows, never just "Released."
        r.value.state === "canceled"
          ? `${provider} accepted the cancel. The pass leaves the plan.`
          : `Cancel sent to ${provider}. It hasn't confirmed yet.`,
    };
  return releaseErrorWords(r.error, provider, bookedBy);
}
