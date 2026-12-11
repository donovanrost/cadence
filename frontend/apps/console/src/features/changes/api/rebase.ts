import { decoders as d, type MissionId, type ApiResult, request } from "@/api/index.ts";
import { changeSetStates } from "../shapes.ts";

/** Changes.md K1: a conflicting staged op is rebased onto the live revision: keep mine / take live. */
export type RebaseChoice = "keep_mine" | "take_live";

const rebased = d.object({
  change_set_id: d.token,
  version: d.integer,
  state: d.known(changeSetStates),
});

export function rebaseOp(
  missionId: MissionId,
  opId: string,
  choice: RebaseChoice,
): Promise<ApiResult<{ change_set_id: string; version: number; state: string }>> {
  return request(
    `/missions/${encodeURIComponent(missionId)}/config/ops/${encodeURIComponent(opId)}/rebase`,
    rebased,
    { method: "POST", body: { choice } },
  );
}
