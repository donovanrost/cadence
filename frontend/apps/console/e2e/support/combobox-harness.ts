import tailwindcss from "@tailwindcss/vite";
import vue from "@vitejs/plugin-vue";
import { fileURLToPath } from "node:url";
import { build, type Rollup } from "vite";

/**
 * A page with nothing but `ApCombobox`, built from the kit's own source, so the a11y spec can check
 * the primitive before any screen uses it (R50b). No server and no console build: Vite bundles the
 * kit and the apogee tokens in memory, and the spec loads the result with `page.setContent`.
 *
 * `window.harness` is the page's reactive state (what the caller's composable would hold): `options`,
 * `matched`, `status`, `modelValue`, `selectedLabel`, plus `searches` and `retries`, the events the
 * combobox emitted.
 */
const root = fileURLToPath(new URL("../..", import.meta.url));
const cssFile = fileURLToPath(new URL("./combobox-harness.css", import.meta.url));
const ENTRY = `${root}__combobox-harness-entry.js`;

const entrySource = (css: string) => `
import ${JSON.stringify(css)};
import { createApp, h, reactive } from "vue";
import { ApCombobox } from "@cadence/apogee-ui";
const harness = reactive({
  options: [], matched: undefined, status: "idle", modelValue: "", selectedLabel: undefined,
  searches: [], retries: 0, clearable: true,
});
window.harness = harness;
createApp({
  render: () =>
    h("main", { style: "max-width: 22rem; padding: 1rem" }, [
      h("h1", "Combobox"),
      h(ApCombobox, {
        label: "Spacecraft", noun: "spacecraft", hint: "Name or SCID.",
        options: harness.options, matched: harness.matched, status: harness.status,
        modelValue: harness.modelValue, selectedLabel: harness.selectedLabel,
        clearable: harness.clearable,
        "onUpdate:modelValue": (value) => { harness.modelValue = value; },
        onSearch: (q) => harness.searches.push(q),
        onRetry: () => { harness.retries += 1; },
      }),
    ]),
}).mount("#app");
`;

export type Built = Readonly<{ js: string; css: string }>;
let built: Promise<Built> | null = null;

/** Bundles the harness once per worker. */
export function buildCombobox(): Promise<Built> {
  built ??= bundle();
  return built;
}

async function bundle(): Promise<Built> {
  const result = await build({
    root,
    configFile: false,
    logLevel: "silent",
    define: { "process.env.NODE_ENV": '"production"' },
    plugins: [
      {
        name: "combobox-harness-entry",
        resolveId: (id) => (id === ENTRY ? id : null),
        load: (id) => (id === ENTRY ? entrySource(cssFile) : null),
      },
      tailwindcss(),
      vue(),
    ],
    build: {
      write: false,
      lib: { entry: ENTRY, formats: ["iife"], name: "ComboboxHarness", fileName: "harness" },
    },
  });
  const outputs = (Array.isArray(result) ? result : [result]).flatMap((one) =>
    "output" in one ? one.output : [],
  );
  const text = (item: Rollup.OutputChunk | Rollup.OutputAsset): string =>
    item.type === "chunk" ? item.code : String(item.source);
  const js = outputs.find((item) => item.type === "chunk");
  const css = outputs.find((item) => item.type === "asset" && item.fileName.endsWith(".css"));
  if (js === undefined || css === undefined) throw new Error("combobox harness: no bundle output");
  return { js: text(js), css: text(css) };
}

/** The HTML to load with `page.setContent`. */
export function harnessPage(bundle: Built): string {
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><title>Combobox harness</title>
<meta name="viewport" content="width=device-width, initial-scale=1"><style>${bundle.css}</style></head>
<body><div id="app"></div><script>${bundle.js.replaceAll("</script", "<\\/script")}</script></body></html>`;
}
