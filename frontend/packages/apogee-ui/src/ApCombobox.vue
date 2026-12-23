<script setup lang="ts" generic="Value extends string">
import { computed, nextTick, ref, watch } from "vue";
import { fieldId } from "./field-id.ts";

/** One result row. `disabled` is the reason the row can't be picked (read with the row). */
export type ApComboboxOption<V extends string> = Readonly<{
  value: V;
  label: string;
  disabled?: string | undefined;
}>;

/**
 * A searchable single pick for any list that grows with the fleet (design-language §6, ARIA 1.2
 * combobox with a list popup). The kit holds the text and the open/active state; the caller owns
 * the search: it listens to `search`, fetches, and passes the current (bounded) `options`, the
 * `matched` total and the `status`. Focus never leaves the input: the active row is named by
 * `aria-activedescendant`. A polite live region stays mounted and says what the list holds; a failed
 * search shows an alert row with Retry (the old options stay).
 */
const props = withDefaults(
  defineProps<{
    label: string;
    /** The rows to choose from now, already bounded by the caller. */
    options: readonly ApComboboxOption<Value>[];
    /** The current value's label, so an archived or unloaded value never shows blank. */
    selectedLabel?: string | undefined;
    /** How many rows match in all (more than `options`: "20 of 312 match"). */
    matched?: number | undefined;
    status?: "idle" | "loading" | "failed" | undefined;
    /** What the rows are, in the live region: "spacecraft", "stations". */
    noun?: string | undefined;
    hint?: string | undefined;
    error?: string | null | undefined;
    required?: boolean | undefined;
    disabled?: boolean | undefined;
    name?: string | undefined;
    hiddenLabel?: boolean | undefined;
    size?: "compact" | "standard" | undefined;
    mono?: boolean | undefined;
    placeholder?: string | undefined;
    /** Shows a Clear button while a value is chosen. */
    clearable?: boolean | undefined;
  }>(),
  {
    status: "idle",
    noun: "results",
    disabled: false,
    hiddenLabel: false,
    size: "standard",
    mono: false,
    clearable: false,
  },
);
const emit = defineEmits<{ search: [query: string]; retry: [] }>();
const model = defineModel<Value | "">({ required: true });

const id = fieldId("ap-combobox");
const listId = `${id}-list`;
const optionId = (index: number) => `${id}-opt-${index}`;
const root = ref<HTMLElement | null>(null);
const input = ref<HTMLInputElement | null>(null);
const open = ref(false);
/** The text being typed; null while the input shows the chosen value. */
const typing = ref<string | null>(null);
const active = ref(0);

const chosenLabel = computed(() => {
  if (model.value === "") return "";
  const known = props.options.find((option) => option.value === model.value);
  return props.selectedLabel ?? known?.label ?? "Not known";
});
const shown = computed(() => typing.value ?? chosenLabel.value);
const hasRows = computed(() => props.options.length > 0);
const expanded = computed(() => open.value && !props.disabled);
const describedBy = computed(
  () =>
    [props.error ? `${id}-error` : null, props.hint ? `${id}-hint` : null]
      .filter(Boolean)
      .join(" ") || undefined,
);
const summary = computed(() => {
  if (!expanded.value || props.status === "failed") return "";
  if (props.status === "loading") return "Searching…";
  const shownCount = props.options.length;
  if (shownCount === 0) return `No ${props.noun} match.`;
  if (props.matched !== undefined && props.matched > shownCount)
    return `${shownCount} of ${props.matched} ${props.noun} match. Keep typing to narrow.`;
  return `${shownCount} ${props.noun} match.`;
});
/** The one row shown inside the list when there is nothing to pick (a listbox needs an option). */
const emptyRow = computed(() => {
  if (props.status === "loading") return "Searching…";
  if (props.status === "failed") return "Search failed";
  return `No ${props.noun} match.`;
});

// New results: the first row is active again (Enter picks the first match until a key moves it).
watch(
  () => props.options,
  () => {
    active.value = 0;
  },
);

function move(to: number) {
  const last = props.options.length - 1;
  if (last < 0) return;
  active.value = Math.min(Math.max(to, 0), last);
  void nextTick(() =>
    root.value?.querySelector(`#${optionId(active.value)}`)?.scrollIntoView?.({ block: "nearest" }),
  );
}
function show() {
  if (open.value) return;
  open.value = true;
  const at = props.options.findIndex((option) => option.value === model.value);
  active.value = Math.max(at, 0);
}
function close() {
  open.value = false;
  typing.value = null;
}
function pick(option: ApComboboxOption<Value>) {
  if (option.disabled !== undefined) return;
  model.value = option.value;
  close();
  emit("search", "");
}
function clear() {
  model.value = "";
  close();
  emit("search", "");
  input.value?.focus();
}
function onInput(event: Event) {
  if (!(event.target instanceof HTMLInputElement)) return;
  typing.value = event.target.value;
  open.value = true;
  active.value = 0;
  emit("search", event.target.value);
}
function onKey(event: KeyboardEvent) {
  switch (event.key) {
    case "ArrowDown":
      event.preventDefault();
      if (open.value) move(active.value + 1);
      else show();
      return;
    case "ArrowUp":
      event.preventDefault();
      if (open.value) move(active.value - 1);
      else show();
      return;
    case "Home":
      if (!open.value) return;
      event.preventDefault();
      move(0);
      return;
    case "End":
      if (!open.value) return;
      event.preventDefault();
      move(props.options.length - 1);
      return;
    case "Enter": {
      const option = open.value ? props.options[active.value] : undefined;
      if (option === undefined) return;
      event.preventDefault();
      pick(option);
      return;
    }
    case "Escape":
      // An open list closes first, then the text clears; with neither, Esc is the screen's.
      if (open.value) {
        event.preventDefault();
        event.stopPropagation();
        open.value = false;
      } else if (typing.value !== null) {
        event.preventDefault();
        event.stopPropagation();
        typing.value = null;
        emit("search", "");
      }
      return;
    case "Tab":
      // A failed search keeps the list open so Tab reaches Retry; focus leaving closes it.
      if (!(open.value && props.status === "failed" && !event.shiftKey)) close();
      return;
  }
}
function onFocusOut(event: FocusEvent) {
  const next = event.relatedTarget;
  if (next instanceof Node && root.value?.contains(next)) return;
  close();
}
</script>

<template>
  <div class="flex flex-col gap-1.5">
    <label :for="id" class="ap-label" :class="hiddenLabel ? 'sr-only' : ''">{{ label }}</label>
    <div ref="root" class="relative flex" @focusout="onFocusOut">
      <input
        :id="id"
        ref="input"
        type="text"
        role="combobox"
        autocomplete="off"
        :name="name"
        :value="shown"
        :placeholder="placeholder"
        :disabled="disabled"
        :required="required"
        :aria-required="required ? 'true' : undefined"
        :aria-invalid="error ? 'true' : undefined"
        :aria-describedby="describedBy"
        aria-autocomplete="list"
        :aria-expanded="expanded ? 'true' : 'false'"
        :aria-controls="expanded ? listId : undefined"
        :aria-activedescendant="expanded && hasRows ? optionId(active) : undefined"
        class="w-full rounded-none border bg-well pl-3 text-readout placeholder:text-text-4 focus:border-readout disabled:cursor-not-allowed disabled:text-text-off"
        :class="[
          error ? 'border-caution' : 'border-line',
          clearable && model !== '' ? 'pr-16' : 'pr-8',
          size === 'compact' ? 'h-8 max-md:h-11' : 'h-[38px] max-md:h-11',
          mono ? 'font-mono text-sm' : 'font-sans text-base',
        ]"
        @input="onInput"
        @keydown="onKey"
        @click="show"
      />
      <button
        v-if="clearable && model !== '' && !disabled"
        type="button"
        class="absolute top-0 right-8 flex h-full w-8 cursor-pointer items-center justify-center border-0 bg-transparent text-text-3 hover:text-readout max-md:w-11"
        :aria-label="`Clear ${label}`"
        @click="clear"
      >
        <span aria-hidden="true">×</span>
      </button>
      <svg
        aria-hidden="true"
        width="10"
        height="10"
        viewBox="0 0 24 24"
        fill="none"
        stroke="currentColor"
        stroke-width="3"
        class="pointer-events-none absolute top-1/2 right-3 -translate-y-1/2 text-text-4"
      >
        <path d="m6 9 6 6 6-6" />
      </svg>
      <div
        v-if="expanded"
        tabindex="-1"
        class="absolute top-full right-0 left-0 z-30 max-h-72 overflow-y-auto border border-line bg-raised py-1"
      >
        <ul :id="listId" role="listbox" :aria-label="label" class="m-0 list-none p-0">
          <template v-if="hasRows">
            <li
              v-for="(option, index) in options"
              :id="optionId(index)"
              :key="option.value"
              role="option"
              tabindex="-1"
              :aria-selected="option.value === model ? 'true' : 'false'"
              :aria-disabled="option.disabled === undefined ? undefined : 'true'"
              class="flex min-h-8 items-center gap-2 px-3 text-base max-md:min-h-11"
              :class="[
                mono ? 'font-mono text-sm' : 'font-sans',
                option.disabled === undefined
                  ? 'cursor-pointer text-readout'
                  : 'cursor-default text-text-4',
                index === active ? 'bg-raised-hi' : '',
              ]"
              @mousedown.prevent
              @click="pick(option)"
              @mousemove="active = index"
            >
              <span aria-hidden="true" class="w-3 shrink-0 text-center">{{
                option.value === model ? "✓" : ""
              }}</span>
              <span class="min-w-0 flex-1 truncate">{{ option.label }}</span>
              <span v-if="option.value === model" class="sr-only">Selected</span>
              <span v-if="option.disabled !== undefined" class="shrink-0 text-sm text-text-3">{{
                option.disabled
              }}</span>
            </li>
          </template>
          <li
            v-else
            role="option"
            aria-disabled="true"
            aria-selected="false"
            class="flex min-h-8 items-center px-3 text-sm text-text-3"
          >
            {{ emptyRow }}
          </li>
        </ul>
        <div
          v-if="status === 'failed'"
          role="alert"
          class="flex items-center gap-3 border-t border-line px-3 py-1.5 text-sm text-caution-text"
        >
          <span>Search failed.</span>
          <button
            type="button"
            class="h-8 cursor-pointer border border-line bg-raised px-3 text-sm text-readout hover:bg-raised-hi max-md:h-11"
            @mousedown.prevent
            @click="emit('retry')"
          >
            Retry
          </button>
        </div>
      </div>
    </div>
    <!-- Stays mounted so the announcement is read when the text changes (ARIA live regions). -->
    <div role="status" aria-live="polite" class="sr-only">{{ summary }}</div>
    <p v-if="hint" :id="`${id}-hint`" class="m-0 text-sm text-text-3">{{ hint }}</p>
    <p v-if="error" :id="`${id}-error`" class="m-0 text-sm text-caution-text">{{ error }}</p>
  </div>
</template>
