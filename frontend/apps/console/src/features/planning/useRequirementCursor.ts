import { computed, ref, type Ref } from "vue";

/**
 * The cursor of the requirements page on screen. The list pages by keyset, so Older goes to the
 * `next_cursor` the page gave and Newer returns to the cursor it came from: the stack holds the
 * `after` of every page walked, the first page being null. `reset` goes back to the first page.
 */
export function useRequirementCursor(): {
  after: Ref<string | null>;
  hasNewer: Ref<boolean>;
  older: (cursor: string) => void;
  newer: () => void;
  reset: () => void;
} {
  const stack = ref<(string | null)[]>([null]);
  return {
    after: computed(() => stack.value[stack.value.length - 1] ?? null),
    hasNewer: computed(() => stack.value.length > 1),
    older: (cursor) => stack.value.push(cursor),
    newer: () => {
      if (stack.value.length > 1) stack.value.pop();
    },
    reset: () => (stack.value = [null]),
  };
}
