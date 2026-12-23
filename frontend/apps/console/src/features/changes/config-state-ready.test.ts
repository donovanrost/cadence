import { flushPromises, mount } from "@vue/test-utils";
import { afterEach, describe, expect, it, vi } from "vite-plus/test";
import { defineComponent, h } from "vue";
import { missionId } from "@/api/index.ts";
import { provideScreenScope } from "@/observability/screen/scope.ts";
import type { ScreenScope } from "@/observability/screen/tracker.ts";
import { answerByPath, configState } from "./fixtures.ts";
import { useConfigState } from "./useConfigState.ts";

vi.mock("@/live", () => ({ useMissionInvalidation: () => undefined }));
afterEach(() => vi.unstubAllGlobals());

/** QA-12901: the shell's staged bar starts the shared config read outside any screen's scope. */
function openReads() {
  let open = 0;
  const scope: ScreenScope = {
    begin: () => {
      open += 1;
      let done = false;
      return () => {
        if (done) return;
        done = true;
        open -= 1;
      };
    },
    beginFrame: () => () => undefined,
    markStale: () => () => undefined,
  };
  return { scope, open: () => open };
}

describe("useConfigState and the screen-ready mark (QA-12901)", () => {
  it("a screen using the config state is not ready until a read the shell started lands", async () => {
    vi.stubGlobal("fetch", answerByPath({ "/missions/m-1/config": configState(["config.stage"]) }));
    const id = missionId("m-1");
    const shell = mount(
      defineComponent({
        setup() {
          useConfigState(id);
          return () => h("i");
        },
      }),
    );
    const { scope, open } = openReads();
    const screen = mount(
      defineComponent({
        setup() {
          provideScreenScope(scope);
          return () => h(defineComponent({ setup: () => (useConfigState(id), () => h("b")) }));
        },
      }),
    );
    expect(open()).toBe(1);
    await flushPromises();
    expect(open()).toBe(0);
    screen.unmount();
    shell.unmount();
  });
});
