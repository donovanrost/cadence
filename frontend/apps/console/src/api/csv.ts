import { ref } from "vue";
import { describeApiError, type ApiResult } from "./http.ts";

/** A CSV cell: text, a number, or nothing (an empty cell). */
export type CsvCell = string | number | null | undefined;

const PLAIN_NUMBER = /^[-+]?(\d+\.?\d*|\.\d+)(e[-+]?\d+)?$/i;

/**
 * One CSV cell. Quotes when it holds a quote, comma or line break (RFC 4180). Text a spreadsheet
 * would run as a formula (leading `=`, `+`, `-`, `@`, tab or CR) gets a leading `'`, so an
 * exported event reason or point name can't execute when the file is opened. A real number, or
 * text that is only a number (`-5`), is left alone.
 */
export function csvCell(v: CsvCell): string {
  if (v === null || v === undefined) return "";
  let t = String(v);
  if (typeof v === "string" && /^[=+\-@\t\r]/.test(t) && !PLAIN_NUMBER.test(t)) t = `'${t}`;
  return /[",\n\r]/.test(t) ? `"${t.replaceAll('"', '""')}"` : t;
}

/** Rows joined with `eol` (no trailing line break); the first row is usually the header. */
export function csvText(rows: readonly (readonly CsvCell[])[], eol = "\r\n"): string {
  return rows.map((row) => row.map(csvCell).join(",")).join(eol);
}

/** Hands `text` to the browser as a file download. */
export function downloadCsv(name: string, text: string): void {
  const url = URL.createObjectURL(new Blob([text], { type: "text/csv;charset=utf-8" }));
  const a = document.createElement("a");
  a.href = url;
  a.download = name;
  a.click();
  URL.revokeObjectURL(url);
}

export type ExportNote = Readonly<{ tone: "caution" | "info"; text: string }>;
/** The file a screen built, and an optional note to show beside it (capped, left out). */
export type ExportFile = Readonly<{ name: string; text: string; note?: ExportNote | null }>;

/**
 * A screen's "Export CSV": `prepare` walks the pages and builds the file (null when there is
 * nothing to export yet); this runs it once at a time, downloads the file and holds the note.
 */
export function useCsvExport(prepare: () => Promise<ApiResult<ExportFile>> | null) {
  const busy = ref(false);
  const note = ref<ExportNote | null>(null);

  async function run() {
    if (busy.value) return;
    const pending = prepare();
    if (!pending) return;
    busy.value = true;
    note.value = null;
    try {
      const r = await pending;
      if (!r.ok) {
        note.value = {
          tone: "caution",
          text: `The export didn't finish: ${describeApiError(r.error)}`,
        };
        return;
      }
      downloadCsv(r.value.name, r.value.text);
      note.value = r.value.note ?? null;
    } finally {
      busy.value = false;
    }
  }

  return { busy, note, run };
}
