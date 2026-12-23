import { onBeforeUnmount, onMounted, ref, type Ref } from "vue";

/**
 * True while `el` overflows (its content scrolls). A scrolling region needs to be keyboard
 * reachable (axe scrollable-region-focusable, ux U30 #3), so bind `tabindex` to it; a region that
 * doesn't scroll stays out of the tab order.
 */
export function useScrollable(el: Readonly<Ref<HTMLElement | null>>): Readonly<Ref<boolean>> {
  const scrollable = ref(false);
  let observer: ResizeObserver | null = null;
  let children: MutationObserver | null = null;
  const measure = () => {
    const node = el.value;
    scrollable.value =
      !!node && (node.scrollHeight > node.clientHeight || node.scrollWidth > node.clientWidth);
  };
  /**
   * QA-2004: the observer only asks for a measure at the next frame. Reading `scrollHeight` inside
   * the callback forces a layout in the middle of the observation pass, and a region whose
   * scrollbar changes its own width then delivers a second notification in the same frame
   * ("ResizeObserver loop completed with undelivered notifications", seen on New command request).
   */
  let frame = 0;
  const schedule = () => {
    if (frame !== 0) return;
    frame = requestAnimationFrame(() => {
      frame = 0;
      measure();
    });
  };
  onMounted(() => {
    const node = el.value;
    if (!node || typeof ResizeObserver === "undefined") return;
    const resize = new ResizeObserver(schedule);
    observer = resize;
    const watchChildren = () => {
      for (const child of Array.from(node.children)) resize.observe(child);
      measure();
    };
    resize.observe(node);
    watchChildren();
    // Route views swap children (the shell's main): keep observing what's there now.
    children = new MutationObserver(watchChildren);
    children.observe(node, { childList: true });
  });
  onBeforeUnmount(() => {
    if (frame !== 0) cancelAnimationFrame(frame);
    observer?.disconnect();
    children?.disconnect();
  });
  return scrollable;
}
