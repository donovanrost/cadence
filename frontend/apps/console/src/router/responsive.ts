import { defineAsyncComponent, defineComponent, h, type Component } from "vue";
import { activeScreenTracker } from "@/observability/screen/scope.ts";
import { useSmallScreen } from "@/shell/viewport.ts";

type Loader = () => Promise<Component | { default: Component }>;

/** A screen chunk still loading holds the screen-ready mark (the screen's own reads start only after it). */
function tracked(label: string, load: Loader): Loader {
  return async () => {
    const done = activeScreenTracker()?.scope.begin(`chunk:${label}`);
    try {
      const loaded = await load();
      done?.("ok");
      return loaded;
    } catch (error) {
      done?.("failed", { kind: "chunk", status: 0 });
      throw error;
    }
  };
}

/**
 * One route, two layouts (Mobile.md: same routes; under 768px the on-call layout). Each side
 * loads lazily; switching the viewport swaps the screen.
 */
export function responsive(desktop: Loader, mobile: Loader): Component {
  const Desktop = defineAsyncComponent(tracked("desktop", desktop));
  const Mobile = defineAsyncComponent(tracked("mobile", mobile));
  return defineComponent({
    name: "ResponsiveScreen",
    setup() {
      const small = useSmallScreen();
      return () => h(small.value ? Mobile : Desktop);
    },
  });
}
