import {
  decoders as d,
  scidRef,
  request,
  type ApiResult,
  type Decoded,
  type MissionId,
  type Scid,
} from "@/api/index.ts";
import { eventReader } from "./targetsEvents.ts";
import { preflightReader } from "./preflight.ts";
import { groupReader } from "./show.ts";
import { groupsBase } from "./submit.ts";

/**
 * "Your GO" on the phone in one read (QA-11701): the oldest request awaiting the viewer's GO on one
 * spacecraft, its re-check and its HOLD acknowledgements (oldest first), each the body of the read
 * it replaces (`GET /command-groups/:id`, `/preflight`, `/events?kind=hold_acknowledged`); null when
 * nothing awaits the viewer there.
 */
export const awaitingGoReader = d.nullable(
  d.object({
    group: groupReader,
    review: preflightReader,
    // bound: one hold_acknowledged event per check key at submit and at each GO decision (apps/cadence_commanding/lib/cadence/commanding/command_groups/group_submission.ex:192, group_decision.ex:325); the read has no cap
    holds: d.array(eventReader, 200),
  }),
);

export type AwaitingGo = NonNullable<Decoded<typeof awaitingGoReader>>;

export function fetchAwaitingGo(
  missionId: MissionId,
  scid: Scid,
  signal?: AbortSignal,
): Promise<ApiResult<AwaitingGo | null>> {
  const target = encodeURIComponent(scidRef(scid));
  return request(
    `${groupsBase(missionId)}/awaiting-go?target=${target}`,
    awaitingGoReader,
    signal ? { signal } : {},
  );
}
