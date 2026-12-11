/** Public API of the alarms feature: the M9 read, shared by Investigate and the Alarms list. */
export {
  sourceStates,
  conditionWords,
  engineeringValue,
  fetchAlarms,
  thresholdsReader,
  type Alarm,
  type Alarms,
  type Thresholds,
} from "./api/index.ts";
export { default as AlarmsMore } from "./AlarmsMore.vue";
export { useAlarmPages, type AlarmsPage } from "./useAlarmPages.ts";
export { formatLimitLike, formatValue, withUnit } from "./format.ts";
export { episodeFor, type Episode, type EpisodeEvent } from "./episodes.ts";
export {
  fetchEpisode,
  fetchEpisodes,
  runEpisodeCommand,
  type CommandOutcome,
  type EpisodeCommand,
  type EpisodeDetail,
} from "./api/index.ts";
export {
  escalationNotice,
  eventState,
  eventText,
  sourceTag,
  statusLine,
  lastValueReadout,
} from "./episodeText.ts";
