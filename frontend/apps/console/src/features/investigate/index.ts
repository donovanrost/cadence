/**
 * Public API of the investigate feature used by other ops screens (Telemetry explore, Mobile J6). The chart
 * now lives in @cadence/apogee-ui as ApTimeSeries; TrendChart stays as an alias for existing callers.
 */
export { fetchHistory, fetchLimitIntervals, type History, type LimitIntervals } from "./api.ts";
export {
  ApTimeSeries as TrendChart,
  type ComparisonSeries,
  type LimitSegment,
  type SeriesPoint,
  type TimeWindow,
} from "@/ui";
export {
  DEFAULT_RANGE,
  formatRate,
  limitSegments,
  limitsCut,
  pickAlarm,
  RANGES,
  rangeWindow,
  ratePerHour,
  sisters,
  toSeries,
  trendSentence,
  type RangeKey,
} from "./model.ts";
export { useAlarmContext } from "./useAlarmContext.ts";
export {
  useEpisodeDetail,
  useSisterAlarms,
  useSisterCount,
  usePointTrend,
  useSpacecraftAlarms,
  useSpacecraftEpisodes,
} from "./useInvestigate.ts";
export { default as EpisodeBar } from "./EpisodeBar.vue";
export { default as TrendBlock } from "./TrendBlock.vue";
/** #695: a point's raw observations, and the charts' time axis. */
export { timeAxes, type TimeAxis } from "./observations/api.ts";
export { AXIS_WORDS } from "./observations/words.ts";
export { default as ObservationsView } from "./observations/ObservationsView.vue";
