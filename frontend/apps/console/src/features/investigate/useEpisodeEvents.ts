import { computed, ref, watch, type Ref } from "vue";
import type { MissionId } from "@/api/index.ts";
import {
  fetchEpisodeEvents,
  type EpisodeDetail,
  type EpisodeEvent,
} from "@/features/alarms/index.ts";

/**
 * QA-13201: the events of the episode on screen. A detail holds only the newest events; the rest
 * are paged in on request (`older()`), and every event a refreshed detail brings is kept, so a
 * window that moves on as new events arrive never drops what the operator already loaded.
 * `shown` is oldest first. `total` is the server's count, so a screen says "N of M" and never
 * draws a cut history as the whole.
 */
export function useEpisodeEvents(
  missionId: Readonly<Ref<MissionId>>,
  detail: Readonly<Ref<EpisodeDetail | null>>,
) {
  const held = ref(new Map<string, EpisodeEvent>());
  const cursor = ref<string | null>(null);
  const forEpisode = ref<string | null>(null);
  let lastTotal = 0;
  const busy = ref(false);
  const failed = ref(false);
  let generation = 0;

  const shown = computed(() =>
    [...held.value.values()].sort((a, b) => Date.parse(a.at) - Date.parse(b.at)),
  );

  watch(
    detail,
    (d) => {
      // A read in flight (null) keeps what is loaded; another episode starts over.
      if (!d) return;
      if (d.id !== forEpisode.value) {
        generation += 1;
        held.value = new Map();
        cursor.value = d.events_older_cursor;
        forEpisode.value = d.id;
        lastTotal = 0;
        busy.value = false;
        failed.value = false;
      }
      // A gap: more events arrived than the window holds, so the newest held is not in it and
      // the window does not touch what is held. Paging older from the window must reach every
      // event, so the window replaces what is held, with its own cursor.
      const inWindow = new Set(d.events.map((e) => e.id));
      const newest = shown.value.at(-1);
      const gap =
        newest !== undefined &&
        !inWindow.has(newest.id) &&
        d.events_total - lastTotal > d.events.length;
      lastTotal = d.events_total;
      if (gap) {
        generation += 1;
        held.value = new Map();
        cursor.value = d.events_older_cursor;
        busy.value = false;
        failed.value = false;
      }
      const next = new Map(held.value);
      for (const e of d.events) next.set(e.id, e);
      held.value = next;
    },
    { immediate: true },
  );

  async function older() {
    const id = forEpisode.value;
    const from = cursor.value;
    if (!id || !from || busy.value) return;
    const mine = generation;
    busy.value = true;
    failed.value = false;
    const r = await fetchEpisodeEvents(missionId.value, id, from);
    if (mine !== generation) return;
    busy.value = false;
    if (!r.ok) {
      failed.value = true;
      return;
    }
    const next = new Map(held.value);
    for (const e of r.value.value.events) next.set(e.id, e);
    held.value = next;
    cursor.value = r.value.nextCursor;
  }

  return {
    shown,
    total: computed(() => detail.value?.events_total ?? 0),
    canLoadOlder: computed(() => cursor.value !== null),
    busy,
    failed,
    older,
  };
}
