import { describe, expect, it } from "vite-plus/test";
import { readFaroConfig } from "./config.ts";

function page(content?: string): Pick<Document, "querySelector"> {
  const doc = document.implementation.createHTMLDocument("t");
  if (content !== undefined) {
    const meta = doc.createElement("meta");
    meta.name = "cadence-faro";
    meta.content = content;
    doc.head.append(meta);
  }
  return doc;
}

const good = JSON.stringify({
  url: "http://127.0.0.1:12347/collect",
  app: "cadence-console",
  environment: "development",
  stack: "qa_f2b__10",
  sampleRate: 0.5,
});

describe("readFaroConfig", () => {
  it("is null without the meta tag, so nothing is loaded", () => {
    expect(readFaroConfig(page(), undefined)).toBeNull();
  });

  it("reads the tag the server rendered", () => {
    expect(readFaroConfig(page(good), undefined)).toEqual({
      url: "http://127.0.0.1:12347/collect",
      app: "cadence-console",
      environment: "development",
      stack: "qa_f2b__10",
      sampleRate: 0.5,
    });
  });

  it("lets the page global turn Faro off", () => {
    expect(readFaroConfig(page(good), "off")).toBeNull();
  });

  it("never lets the page global turn Faro on", () => {
    const own = {
      url: "http://127.0.0.1:1/collect",
      app: "x",
      environment: "y",
      stack: null,
      sampleRate: 1,
    };
    expect(readFaroConfig(page(), own)).toBeNull();
    expect(readFaroConfig(page(), "on")).toBeNull();
  });

  it("is null for anything malformed", () => {
    expect(readFaroConfig(page("not json"), undefined)).toBeNull();
    expect(readFaroConfig(page("{}"), undefined)).toBeNull();
    expect(readFaroConfig(page(good.replace("http://", "ftp://")), undefined)).toBeNull();
    expect(readFaroConfig(page(good.replace("0.5", "2")), undefined)).toBeNull();
  });
});
