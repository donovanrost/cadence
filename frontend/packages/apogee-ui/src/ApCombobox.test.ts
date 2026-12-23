import { mount, type VueWrapper } from "@vue/test-utils";
import { afterEach, describe, expect, it } from "vite-plus/test";
import { nextTick } from "vue";
import ApCombobox, { type ApComboboxOption } from "./ApCombobox.vue";

const rows: readonly ApComboboxOption<string>[] = [
  { value: "a", label: "Aurora SCID 101" },
  { value: "b", label: "Borealis SCID 102" },
  { value: "c", label: "Cirrus SCID 103", disabled: "Retired from the fleet." },
];

let wrapper: VueWrapper | null = null;
afterEach(() => {
  wrapper?.unmount();
  wrapper = null;
});

function mountBox(props: Record<string, unknown> = {}) {
  const w = mount(ApCombobox, {
    attachTo: document.body,
    props: {
      label: "Spacecraft",
      modelValue: "",
      options: rows,
      noun: "spacecraft",
      "onUpdate:modelValue": (value: string) => void w.setProps({ modelValue: value }),
      ...props,
    },
  });
  wrapper = w;
  return w;
}
type Box = ReturnType<typeof mountBox>;
const input = (w: Box) => w.get("input");
const press = (w: Box, key: string, init: KeyboardEventInit = {}) =>
  input(w).trigger("keydown", { key, ...init });
const live = (w: Box) => w.get('[role="status"]').text();

describe("ApCombobox ARIA wiring", () => {
  it("is a labelled combobox that names its listbox and active option", async () => {
    const w = mountBox();
    const box = input(w);
    expect(box.attributes("role")).toBe("combobox");
    expect(box.attributes("aria-autocomplete")).toBe("list");
    expect(box.attributes("aria-expanded")).toBe("false");
    expect(box.attributes("aria-controls")).toBeUndefined();
    expect(w.get("label").attributes("for")).toBe(box.attributes("id"));
    await press(w, "ArrowDown");
    const list = w.get('[role="listbox"]');
    expect(box.attributes("aria-expanded")).toBe("true");
    expect(box.attributes("aria-controls")).toBe(list.attributes("id"));
    const first = w.findAll('[role="option"]')[0];
    expect(box.attributes("aria-activedescendant")).toBe(first?.attributes("id"));
    expect(list.attributes("aria-label")).toBe("Spacecraft");
  });

  it("keeps focus on the input and carries required, invalid, hint and error like ApSelect", () => {
    const w = mountBox({ required: true, error: "Pick one.", hint: "Name or SCID." });
    const box = input(w);
    box.element.focus();
    expect(document.activeElement).toBe(box.element);
    expect(box.attributes("aria-required")).toBe("true");
    expect(box.attributes("aria-invalid")).toBe("true");
    const ids = (box.attributes("aria-describedby") ?? "").split(" ");
    expect(ids).toHaveLength(2);
    expect(ids[0]).toMatch(/-error$/);
    expect(ids[1]).toMatch(/-hint$/);
  });

  it("hides the label visually but keeps it with hiddenLabel", () => {
    const w = mountBox({ hiddenLabel: true });
    expect(w.get("label").classes()).toContain("sr-only");
  });
});

describe("ApCombobox keys", () => {
  it("ArrowDown opens, then moves; ArrowUp moves back; Home and End jump", async () => {
    const w = mountBox();
    const active = () => input(w).attributes("aria-activedescendant");
    const ids = () => w.findAll('[role="option"]').map((o) => o.attributes("id"));
    await press(w, "ArrowDown");
    expect(active()).toBe(ids()[0]);
    await press(w, "ArrowDown");
    expect(active()).toBe(ids()[1]);
    await press(w, "ArrowUp");
    expect(active()).toBe(ids()[0]);
    await press(w, "End");
    expect(active()).toBe(ids()[2]);
    await press(w, "ArrowDown");
    expect(active()).toBe(ids()[2]);
    await press(w, "Home");
    expect(active()).toBe(ids()[0]);
  });

  it("Enter picks the first match until a key moves it, then the active one", async () => {
    const w = mountBox();
    await input(w).setValue("a");
    await press(w, "Enter");
    expect(w.props("modelValue")).toBe("a");
    expect(input(w).attributes("aria-expanded")).toBe("false");

    await press(w, "ArrowDown");
    await press(w, "ArrowDown");
    await press(w, "Enter");
    expect(w.props("modelValue")).toBe("b");
  });

  it("does not pick a disabled row, and says why", async () => {
    const w = mountBox();
    await press(w, "ArrowDown");
    await press(w, "End");
    const row = w.findAll('[role="option"]')[2];
    expect(row?.attributes("aria-disabled")).toBe("true");
    expect(row?.text()).toContain("Retired from the fleet.");
    await press(w, "Enter");
    expect(w.props("modelValue")).toBe("");
  });

  it("Esc closes the list, then clears the text, then yields to the screen", async () => {
    const w = mountBox();
    await input(w).setValue("bor");
    expect(w.emitted("search")?.at(-1)).toEqual(["bor"]);
    const first = new KeyboardEvent("keydown", { key: "Escape", cancelable: true, bubbles: true });
    input(w).element.dispatchEvent(first);
    await nextTick();
    expect(first.defaultPrevented).toBe(true);
    expect(input(w).attributes("aria-expanded")).toBe("false");
    expect((input(w).element as HTMLInputElement).value).toBe("bor");

    const second = new KeyboardEvent("keydown", { key: "Escape", cancelable: true, bubbles: true });
    input(w).element.dispatchEvent(second);
    await nextTick();
    expect(second.defaultPrevented).toBe(true);
    expect((input(w).element as HTMLInputElement).value).toBe("");
    expect(w.emitted("search")?.at(-1)).toEqual([""]);

    const third = new KeyboardEvent("keydown", { key: "Escape", cancelable: true, bubbles: true });
    input(w).element.dispatchEvent(third);
    expect(third.defaultPrevented).toBe(false);
  });

  it("Tab leaves without picking and closes", async () => {
    const w = mountBox();
    await input(w).setValue("a");
    await press(w, "Tab");
    expect(input(w).attributes("aria-expanded")).toBe("false");
    expect(w.props("modelValue")).toBe("");
  });
});

describe("ApCombobox selection", () => {
  it("emits search on every keystroke and picks with a click", async () => {
    const w = mountBox();
    await input(w).setValue("au");
    expect(w.emitted("search")).toEqual([["au"]]);
    await w.findAll('[role="option"]')[1]?.trigger("click");
    expect(w.props("modelValue")).toBe("b");
    expect((input(w).element as HTMLInputElement).value).toBe("Borealis SCID 102");
  });

  it("marks the chosen row with a check mark and the word Selected, not colour alone", async () => {
    const w = mountBox({ modelValue: "b" });
    await press(w, "ArrowDown");
    const [a, b] = w.findAll('[role="option"]');
    expect(a?.attributes("aria-selected")).toBe("false");
    expect(b?.attributes("aria-selected")).toBe("true");
    expect(b?.text()).toContain("✓");
    expect(b?.text()).toContain("Selected");
    expect(input(w).attributes("aria-activedescendant")).toBe(b?.attributes("id"));
  });

  it("clears the value with a labelled button when clearable", async () => {
    const w = mountBox({ modelValue: "a", clearable: true });
    await w.get('button[aria-label="Clear Spacecraft"]').trigger("click");
    expect(w.props("modelValue")).toBe("");
    expect(w.find('button[aria-label="Clear Spacecraft"]').exists()).toBe(false);
  });
});

describe("ApCombobox selectedLabel", () => {
  it("shows the label of a value the options don't hold, never blank", () => {
    const w = mountBox({ modelValue: "gone", selectedLabel: "Zephyr SCID 900" });
    expect((input(w).element as HTMLInputElement).value).toBe("Zephyr SCID 900");
  });

  it("falls back to the option's label, then to Not known, and never shows the id", () => {
    const known = mountBox({ modelValue: "a" });
    expect((input(known).element as HTMLInputElement).value).toBe("Aurora SCID 101");
    known.unmount();
    const unknown = mountBox({ modelValue: "id-9f3" });
    expect((input(unknown).element as HTMLInputElement).value).toBe("Not known");
  });

  it("shows the typed text over the chosen label while typing", async () => {
    const w = mountBox({ modelValue: "a" });
    await input(w).setValue("zz");
    expect((input(w).element as HTMLInputElement).value).toBe("zz");
  });
});

describe("ApCombobox live region", () => {
  it("stays mounted, and says what the list holds", async () => {
    const w = mountBox({ matched: 312, options: rows.slice(0, 2) });
    expect(w.get('[role="status"]').attributes("aria-live")).toBe("polite");
    expect(live(w)).toBe("");
    await press(w, "ArrowDown");
    expect(live(w)).toBe("2 of 312 spacecraft match. Keep typing to narrow.");
    await w.setProps({ matched: 2 });
    expect(live(w)).toBe("2 spacecraft match.");
    await w.setProps({ status: "loading" });
    expect(live(w)).toBe("Searching…");
    await w.setProps({ status: "idle", options: [], matched: 0 });
    expect(live(w)).toBe("No spacecraft match.");
    await press(w, "Escape");
    expect(live(w)).toBe("");
    expect(w.find('[role="status"]').exists()).toBe(true);
  });

  it("keeps a listbox with one disabled row when there is nothing to pick", async () => {
    const w = mountBox({ options: [], status: "loading" });
    await press(w, "ArrowDown");
    const only = w.findAll('[role="option"]');
    expect(only).toHaveLength(1);
    expect(only[0]?.attributes("aria-disabled")).toBe("true");
    expect(only[0]?.text()).toBe("Searching…");
    expect(input(w).attributes("aria-activedescendant")).toBeUndefined();
    await press(w, "Enter");
    expect(w.props("modelValue")).toBe("");
  });
});

describe("ApCombobox failed search", () => {
  it("shows an alert row with Retry, keeps the old options, and emits retry", async () => {
    const w = mountBox({ status: "failed" });
    await press(w, "ArrowDown");
    const alert = w.get('[role="alert"]');
    expect(alert.text()).toContain("Search failed.");
    expect(w.findAll('[role="option"]')).toHaveLength(rows.length);
    expect(live(w)).toBe("");
    await alert.get("button").trigger("click");
    expect(w.emitted("retry")).toHaveLength(1);
  });

  it("Tab from the input reaches Retry while the list stays open", async () => {
    const w = mountBox({ status: "failed" });
    await press(w, "ArrowDown");
    await press(w, "Tab");
    expect(input(w).attributes("aria-expanded")).toBe("true");
    const retry = w.get('[role="alert"] button');
    expect(retry.text()).toBe("Retry");
    (retry.element as HTMLButtonElement).focus();
    await retry.trigger("focusout", { relatedTarget: null });
    expect(input(w).attributes("aria-expanded")).toBe("false");
  });

  it("with no options the failed row reads Search failed inside the listbox", async () => {
    const w = mountBox({ status: "failed", options: [] });
    await press(w, "ArrowDown");
    expect(w.get('[role="option"]').text()).toBe("Search failed");
    expect(w.get('[role="alert"] button').text()).toBe("Retry");
  });
});

describe("ApCombobox bounds", () => {
  it("renders exactly the options it is given (the caller bounds them)", async () => {
    const many = Array.from({ length: 200 }, (_, i) => ({
      value: `v${i}`,
      label: `Craft ${i} SCID ${i}`,
    }));
    const w = mountBox({ options: many, matched: 5000 });
    await press(w, "ArrowDown");
    expect(w.findAll('[role="option"]')).toHaveLength(200);
    expect(live(w)).toBe("200 of 5000 spacecraft match. Keep typing to narrow.");
  });

  it("does not open when disabled", async () => {
    const w = mountBox({ disabled: true });
    await press(w, "ArrowDown");
    expect(w.find('[role="listbox"]').exists()).toBe(false);
  });
});
