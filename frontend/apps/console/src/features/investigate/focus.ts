import { spacecraftIdOf, type SpacecraftId, type SpacecraftLocator } from "@/api/index.ts";

/**
 * The spacecraft ids a live invalidation is narrowed to (`useMissionInvalidation` focus). A detail
 * read goes by SCID before the row is known (R94), and a hint names ids, so the id comes from the
 * row when the screen has it; until then no focus (null) rather than a wrong one.
 */
export function focusIds(
  known: SpacecraftId | null | undefined,
  ref: SpacecraftLocator,
): readonly SpacecraftId[] | null {
  const id = known ?? spacecraftIdOf(ref);
  return id === null ? null : [id];
}
