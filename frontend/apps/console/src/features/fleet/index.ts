/**
 * Public API of the fleet feature (approved by lead). Other features import fleet data and the
 * matrix only from here.
 */
export {
  fleetStates,
  type Fleet,
  type FleetEnvelope,
  type FleetLayout,
  type FleetLayoutRow,
  type FleetNeighbour,
  type FleetOne,
  type FleetPage,
  type FleetQuery,
  type FleetSpacecraft,
  type FleetState,
  type MatchedCounts,
  type PlacedRow,
  type Placeable,
  type RawLimitState,
} from "./api.ts";
export {
  FLEET_POLL_OFFLINE_S,
  FLEET_REFETCH_GAP_MS,
  FLEET_TELEMETRY_GAP_MS,
  throttle,
  useFleetRoster,
} from "./useFleetRoster.ts";
export { fleetOpState, fleetStateWord, layoutMatrix, matrixNaturalHeight } from "./matrix.ts";
export { worstPointLabel, worstPointWhen } from "./worstPoint.ts";
export { default as FleetMatrix } from "./FleetMatrix.vue";
export { default as FleetStatStrip } from "./FleetStatStrip.vue";
export { statTiles } from "./stats.ts";
export { default as TelemetryDegraded } from "./TelemetryDegraded.vue";
export { nextContact } from "./filters.ts";
export { useCoarseNow } from "./coarseClock.ts";
/** The top bar's fleet posture (ux IA §Top bar), shared with the dashboard cockpit. */
export { default as FleetPosture } from "./posture/FleetPosture.vue";
export { postureChips, postureFromCounts } from "./posture/posture.ts";
/** Identity reads: names by id or SCID, and the search behind a spacecraft `ApCombobox` (R50b). */
export {
  fetchSpacecraftNames,
  fetchTargetIds,
  fetchSpacecraftSearch,
  type SpacecraftName,
  type SpacecraftSearchPage,
} from "./api.ts";
export { useSpacecraftNames, type SpacecraftNames } from "./useSpacecraftNames.ts";
export { useSpacecraftSearch, type SpacecraftSearch } from "./useSpacecraftSearch.ts";
export { useFleetSpacecraft, usePlanePeersOf } from "./useFleetSpacecraft.ts";
export { useFleetRows, type FleetRows } from "./useFleetRows.ts";
export { default as SpacecraftPicker } from "./SpacecraftPicker.vue";
export { useFleetLayout } from "./useFleetLayout.ts";
export { useFleetPlanes } from "./useFleetPlanes.ts";
export { useSpacecraftByScids } from "./useSpacecraftByScids.ts";
export { useNamesOnDemand } from "./useNamesOnDemand.ts";
