/**
 * Public API of the fleet feature (approved by lead). Other features import fleet data and the
 * matrix only from here.
 */
export {
  fleetStates,
  type Fleet,
  type FleetSpacecraft,
  type FleetState,
  type RawLimitState,
} from "./api.ts";
export {
  FLEET_POLL_OFFLINE_S,
  FLEET_REFETCH_GAP_MS,
  FLEET_TELEMETRY_GAP_MS,
  throttle,
  useFleet,
} from "./useFleet.ts";
export { fleetOpState, fleetStateWord, layoutMatrix, matrixNaturalHeight } from "./matrix.ts";
export { worstPointLabel, worstPointWhen } from "./worstPoint.ts";
export { default as FleetMatrix } from "./FleetMatrix.vue";
export { default as FleetStatStrip } from "./FleetStatStrip.vue";
export { statTiles } from "./stats.ts";
export { default as TelemetryDegraded } from "./TelemetryDegraded.vue";
export { nextContact } from "./filters.ts";
/** The top bar's fleet posture (ux IA §Top bar), shared with the dashboard cockpit. */
export { default as FleetPosture } from "./posture/FleetPosture.vue";
export { postureChips, postureFromCounts } from "./posture/posture.ts";
