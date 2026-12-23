import "@fontsource/saira/400.css";
import "@fontsource/saira/500.css";
import "@fontsource/saira/600.css";
import "@fontsource/saira-condensed/500.css";
import "@fontsource/saira-condensed/600.css";
import "@fontsource/saira-condensed/700.css";
import "@fontsource/azeret-mono/400.css";
import "@fontsource/azeret-mono/500.css";
import "@fontsource/azeret-mono/600.css";
import "./styles/app.css";
import { createApp } from "vue";
import App from "./App.vue";
import { installErrorHandlers } from "./observability/errors.ts";
import { createConsoleRouter } from "./router/index.ts";
import { readFaroConfig } from "./observability/config.ts";

const router = createConsoleRouter();

// Faro loads only when the server configured it (never in production). The import starts before
// mount but nothing waits for it: the boot request of a cold load may go untraced (DEC-F1-1).
const faro = readFaroConfig(document, Reflect.get(window, "__CADENCE_FARO__"));
if (faro) {
  import("./observability/faro/start.ts")
    .then((module) => module.startFaro(faro, router))
    .catch((error: unknown) => console.warn("Faro did not start", error));
}

// oxlint-disable-next-line typescript/no-unsafe-argument -- vue-tsc checks the SFC constructor at this registration or render boundary.
const app = createApp(App);
installErrorHandlers(app, { router });
app.use(router).mount("#app");
