import { configKind, opActions } from "../shapes.ts";
import { decoders, type Decoded, type MissionId, type ApiResult, request } from "@/api/index.ts";
import { previewReader } from "../actions.ts";
import { type StageResult, stageResultReader } from "./actions.ts";

const { array, integer, nullable, object, string } = decoders;

export const rollbackReader = object({
  target: integer,
  head: integer,
  reverts: array(integer, 1000),
  summary: string,
  ops: array(
    object({ kind: configKind, entity_id: nullable(string), action: decoders.known(opActions) }),
    5000,
  ),
  outside: array(object({ kind: configKind, entity_id: nullable(string) }), 5000),
  preview: nullable(previewReader),
});

export type RollbackPreview = Decoded<typeof rollbackReader>;

const base = (missionId: MissionId) => `/missions/${encodeURIComponent(missionId)}/config/rollback`;

/** Previews rolling back to `to`, checked like any change. Writes nothing. */
export function fetchRollback(
  key: Readonly<{ missionId: MissionId; to: number }>,
  signal: AbortSignal,
): Promise<ApiResult<RollbackPreview>> {
  return request(`${base(key.missionId)}?to=${key.to}`, rollbackReader, { signal });
}

/** Stages the rollback as one change in a new change set; review and apply as usual. */
export function stageRollback(missionId: MissionId, to: number): Promise<ApiResult<StageResult>> {
  return request(base(missionId), stageResultReader, {
    method: "POST",
    body: { to },
  });
}
