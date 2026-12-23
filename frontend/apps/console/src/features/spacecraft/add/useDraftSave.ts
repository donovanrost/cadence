import { onScopeDispose, watch } from "vue";
import { createDebouncer } from "@/debounce.ts";
import { saveDraft, type Draft } from "./draft.ts";

/** Quiet time before the draft is written to session storage. */
export const DRAFT_SAVE_MS = 400;

/**
 * Keeps the draft in session storage without writing it on every keystroke: the write follows a
 * pause in typing, and a pending one is made when the screen closes or the page is left (a reload
 * or a tab closed within the pause), so `×` and a reload still keep the draft (MS2, QA-MS202).
 * The manifest is a raw object (see AddSpacecraftScreen), so the watch reads the fields, not the
 * rows of the file (QA-2510).
 */
export function useDraftSave(missionId: string, draft: Draft): void {
  const debounce = createDebouncer(DRAFT_SAVE_MS);
  const write = () => saveDraft(missionId, draft);
  watch(draft, () => debounce.run(write), { deep: true });
  const flush = () => {
    if (!debounce.pending()) return;
    debounce.cancel();
    write();
  };
  window.addEventListener("pagehide", flush);
  onScopeDispose(() => {
    window.removeEventListener("pagehide", flush);
    flush();
  });
}
