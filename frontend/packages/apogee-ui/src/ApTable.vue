<script setup lang="ts" generic="Row">
import { computed, onBeforeUnmount, onMounted, ref } from "vue";
import { NOT_KNOWN } from "./lib/format.ts";
import { revealInline } from "./lib/reveal.ts";
import { useScrollable } from "./lib/scrollable.ts";
import { useRowWindow, type VirtualOptions } from "./lib/virtualRows.ts";

/**
 * Data table. Columns declare alignment and mono; cells render through `#cell-<key>` slots
 * (default: the row's value as text). The Name cell is the row link; never whole-row click.
 */
export type ApColumn<K extends string = string> = Readonly<{
  key: K;
  label: string;
  align?: "start" | "end";
  mono?: boolean;
  /** Visually hidden header (e.g. an actions column). */
  hiddenLabel?: boolean;
}>;

const props = defineProps<{
  columns: readonly ApColumn[];
  rows: readonly Row[];
  rowKey: (row: Row) => string;
  caption?: string | undefined;
  /** Wash + tint for problem rows. */
  rowState?: (row: Row) => "crit" | "caution" | "stale" | null | undefined;
  /**
   * Opt-in windowing for long tables (off by default): only the rows in view, plus `overscan`
   * (default 10) either side, render between spacer rows. Every row must be `rowHeight` px tall.
   * The table reports `aria-rowcount` and each row its `aria-rowindex`; a focused row stays
   * rendered, so Tab walks every row. Known limit: the browser's find-in-page (Ctrl+F) can't see
   * rows that aren't rendered; give the table a filter (Fleet's) instead.
   */
  virtual?: VirtualOptions | undefined;
  /** The element that scrolls the rows; default the nearest scrolling ancestor, else the page. */
  scroller?: HTMLElement | null | undefined;
  /**
   * The table is its own scroll box, both ways (OpsLists.md › Fleet, option A): it fills its
   * parent's height, the heading row stays at the top and the first column at the left, and a
   * row tabbed to scrolls in below the heading, never under it. Always a focusable region named
   * by `caption`. The parent gives it a bounded height.
   */
  scrollBox?: boolean | undefined;
}>();

/**
 * A plain cell: text, a finite number or a boolean prints as is, nothing prints as empty, and
 * anything else (an object, an array, NaN) says "Not known" instead of `[object Object]` (QA-2504).
 * A cell with real content uses the `cell` slot.
 */
function cellText(row: Row, key: string): string {
  if (row === null || typeof row !== "object") return "";
  const value: unknown = Reflect.get(row, key);
  if (value === null || value === undefined) return "";
  if (typeof value === "string" || typeof value === "boolean") return String(value);
  if (typeof value === "number" && Number.isFinite(value)) return String(value);
  return NOT_KNOWN;
}

/**
 * A table wider than the screen scrolls sideways: keyboard reachable and named then (qa §6). The
 * wrapper is positioned, so a header's sr-only label (absolute) is clipped with the table instead
 * of widening the page (#1027: Playlists' Actions label, 148 px at 390).
 */
const wrapper = ref<HTMLElement | null>(null);
const scrollable = useScrollable(wrapper);
const scrolls = computed(() => scrollable.value || props.scrollBox === true);

/**
 * A link or control Tab lands on inside a table that scrolls sideways comes fully into view (#189:
 * a Source file link cut off at 390). In a scrollBox it clears the sticky Name column, and the Name
 * column itself never needs it.
 */
function showFocused(event: FocusEvent) {
  const box = wrapper.value;
  const el = event.target;
  if (!box || !scrolls.value || !(el instanceof HTMLElement) || el === box) return;
  if (!props.scrollBox) return revealInline(box, el);
  const cell = el.closest("td, th");
  if (cell instanceof HTMLTableCellElement && cell.cellIndex === 0) return;
  revealInline(box, el, { start: head.value?.querySelector("th")?.offsetWidth ?? 0 });
}

/** scrollBox: the heading's height is the scroll padding, so focus never lands under it. */
const head = ref<HTMLElement | null>(null);
const headHeight = ref(0);
let headObserver: ResizeObserver | null = null;
onMounted(() => {
  const el = head.value;
  if (!props.scrollBox || !el) return;
  headHeight.value = el.offsetHeight;
  if (typeof ResizeObserver === "undefined") return;
  headObserver = new ResizeObserver(() => (headHeight.value = el.offsetHeight));
  headObserver.observe(el);
});
onBeforeUnmount(() => headObserver?.disconnect());

const body = ref<HTMLElement | null>(null);
/** `virtual` in force: a table of `virtual.above` rows or fewer renders plainly (R95). */
const windowed = computed(() =>
  props.virtual && props.rows.length > (props.virtual.above ?? 0) ? props.virtual : undefined,
);
const win = useRowWindow(
  body,
  computed(() => props.rows.length),
  windowed,
  computed(() => props.scroller ?? (props.scrollBox ? wrapper.value : undefined)),
  wrapper,
);
/** Before the first measurement a virtual table renders only this many rows, not all of them. */
const FIRST_PAINT = 50;
/** The rows to render, each with its 0-based index in `rows`. */
const shown = computed(() => {
  const w = windowed.value ? win.value : null;
  const start = w?.start ?? 0;
  const list = w
    ? props.rows.slice(w.start, w.end)
    : windowed.value
      ? props.rows.slice(0, FIRST_PAINT)
      : props.rows;
  return list.map((row, i) => ({ row, index: start + i }));
});

/**
 * scrollBox stickies need opaque fills (rows pass under them) and, under border-collapse, lose
 * their borders, so their rules are inset shadows. A sticky Name cell keeps its row's wash as a
 * layer over the panel fill.
 */
const STICKY_HEAD = "sticky top-0 z-[2] bg-panel shadow-[inset_0_-1px_0_var(--color-hairline)]";
const STICKY_CORNER =
  "sticky top-0 left-0 z-[3] bg-panel shadow-[inset_-1px_-1px_0_var(--color-hairline)]";
const STICKY_NAME = "sticky left-0 z-[1] bg-panel shadow-[inset_-1px_0_0_var(--color-hairline)]";
const WASH_LAYER = {
  crit: "bg-[image:linear-gradient(var(--apogee-wash-crit),var(--apogee-wash-crit))]",
  caution: "bg-[image:linear-gradient(var(--apogee-wash-caution),var(--apogee-wash-caution))]",
} as const;
function headSticky(i: number): string {
  if (!props.scrollBox) return "";
  return i === 0 ? STICKY_CORNER : STICKY_HEAD;
}
function cellSticky(row: Row, i: number): string {
  if (!props.scrollBox || i !== 0) return "";
  const state = props.rowState?.(row);
  return `${STICKY_NAME} ${state === "crit" || state === "caution" ? WASH_LAYER[state] : ""}`;
}

defineSlots<
  {
    [K in `cell-${string}`]?: (props: { row: Row }) => unknown;
  } & {
    cell?: (props: { row: Row; column: ApColumn }) => unknown;
    footer?: () => unknown;
  }
>();
</script>

<template>
  <div
    ref="wrapper"
    :class="scrollBox ? 'relative h-full overflow-auto' : 'relative overflow-x-auto'"
    :style="scrollBox && headHeight ? { scrollPaddingTop: `${headHeight}px` } : undefined"
    :tabindex="scrolls ? 0 : undefined"
    :role="scrolls ? 'region' : undefined"
    :aria-label="scrolls ? (props.caption ?? 'Table') : undefined"
    @focusin="showFocused"
  >
    <table
      class="w-full border-collapse text-md"
      :aria-rowcount="windowed ? rows.length + 1 : undefined"
    >
      <caption v-if="caption" class="sr-only">
        {{
          caption
        }}
      </caption>
      <thead ref="head">
        <tr :aria-rowindex="windowed ? 1 : undefined">
          <th
            v-for="(column, c) in columns"
            :key="column.key"
            scope="col"
            class="border-b border-hairline px-4 py-2.5 font-display text-xs font-semibold tracking-tag whitespace-nowrap text-text-4 uppercase"
            :class="[column.align === 'end' ? 'text-right' : 'text-left', headSticky(c)]"
          >
            <span :class="column.hiddenLabel ? 'sr-only' : ''">{{ column.label }}</span>
          </th>
        </tr>
      </thead>
      <tbody ref="body">
        <tr v-if="windowed && win && win.before > 0" aria-hidden="true">
          <td :colspan="columns.length" :style="{ height: `${win.before}px`, padding: 0 }" />
        </tr>
        <tr
          v-for="{ row, index } in shown"
          :key="rowKey(row)"
          :aria-rowindex="windowed ? index + 2 : undefined"
          :style="windowed ? { height: `${windowed.rowHeight}px` } : undefined"
          class="border-b border-hairline-faint last:border-b-0"
          :class="{
            'bg-[var(--apogee-wash-crit)]': rowState?.(row) === 'crit',
            'bg-[var(--apogee-wash-caution)]': rowState?.(row) === 'caution',
          }"
        >
          <td
            v-for="(column, c) in columns"
            :key="column.key"
            class="px-4 py-2.5 align-middle"
            :class="[
              column.align === 'end' ? 'text-right tabular' : 'text-left',
              column.mono ? 'font-mono whitespace-nowrap' : '',
              // Windowing needs every row at rowHeight: a narrow table scrolls sideways, never wraps.
              windowed ? 'whitespace-nowrap' : '',
              cellSticky(row, c),
            ]"
          >
            <slot :name="`cell-${column.key}`" :row="row">
              <slot name="cell" :row="row" :column="column">{{ cellText(row, column.key) }}</slot>
            </slot>
          </td>
        </tr>
        <tr v-if="windowed && win && win.after > 0" aria-hidden="true">
          <td :colspan="columns.length" :style="{ height: `${win.after}px`, padding: 0 }" />
        </tr>
      </tbody>
    </table>
    <slot name="footer" />
  </div>
</template>
