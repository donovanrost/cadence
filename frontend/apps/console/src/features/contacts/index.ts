/** Public API of the contacts feature (Now A4 reuses the passes read and its Gantt mapping). */
export { type Pass, type Passes } from "./api/index.ts";
export { fetchPasses, fetchPassPage } from "./api/index.ts";
export { fetchPassOrContact } from "./api/index.ts";
export { passGantt } from "./gantt.ts";
export { usePasses } from "./usePasses.ts";
export { usePassClock } from "./passClock.ts";
export { default as ListenerOverlapNote } from "./ListenerOverlapNote.vue";
export { readinessTag } from "./readiness.ts";
export { contactsSections } from "./sections.ts";
