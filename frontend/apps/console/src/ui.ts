/**
 * The console's UI import surface: the Apogee package plus app-specific view helpers.
 * Features import UI, formatting and the shared clock from "@/ui".
 */
export * from "@cadence/apogee-ui";
export { default as ApRemote } from "./api/ApRemote.vue";
export { default as PagedMore } from "./api/PagedMore.vue";
export { default as PagedTailAge } from "./api/PagedTailAge.vue";
export { useInPlaceSwap } from "./in-place-swap.ts";
export { focusAfterRemove } from "./list-focus.ts";
export { default as OutcomeCallout } from "./OutcomeCallout.vue";
export { outcomeRole, type OutcomeTone } from "./outcome-role.ts";
export { useActed } from "./acted.ts";
