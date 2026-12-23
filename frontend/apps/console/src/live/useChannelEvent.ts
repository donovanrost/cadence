import { onScopeDispose, watch, type Ref } from "vue";
import { decode, type Reader } from "@/api/decode.ts";
import { useScreenFrames } from "@/observability/screen/scope.ts";
import { acquireChannel, onReconnect } from "./socket.ts";

/**
 * Listens to `event` on `topic` while the owner's scope lives; follows topic changes
 * (null = not subscribed). Payloads are decoded with `read`; malformed payloads are dropped
 * and reported to `onMalformed`. `onResync` runs after a reconnect so the owner can refetch.
 *
 * `firstFrame`: the topic pushes a snapshot on subscribe, so the screen is not ready until the
 * first event on it arrives (decoded or malformed), the topic goes null, or the owner ends.
 */
export function useChannelEvent<T>(
  topic: Readonly<Ref<string | null>>,
  event: string,
  read: Reader<T>,
  handlers: Readonly<{
    onEvent: (payload: T) => void;
    onResync?: () => void;
    onMalformed?: (message: string) => void;
    firstFrame?: boolean;
  }>,
) {
  let cleanup: (() => void) | null = null;
  const frames = useScreenFrames();
  let frame: ((outcome: "ok" | "malformed" | "cancelled") => void) | null = null;
  const settle = (outcome: "ok" | "malformed" | "cancelled") => {
    frame?.(outcome);
    frame = null;
  };

  const stopTopic = watch(
    topic,
    (current) => {
      cleanup?.();
      cleanup = null;
      settle("cancelled");
      if (current === null) return;
      if (handlers.firstFrame) frame = frames.begin(event);
      const { channel, release } = acquireChannel(current);
      const ref = channel.on(event, (payload: unknown) => {
        const result = decode(read, payload);
        settle(result.ok ? "ok" : "malformed");
        if (result.ok) handlers.onEvent(result.value);
        else handlers.onMalformed?.(result.error.message);
      });
      const stopResync = handlers.onResync ? onReconnect(handlers.onResync) : () => undefined;
      cleanup = () => {
        channel.off(event, ref);
        stopResync();
        release();
      };
    },
    { immediate: true },
  );

  onScopeDispose(() => {
    stopTopic();
    cleanup?.();
    cleanup = null;
    settle("cancelled");
  });
}
