import { describe, expect, it } from "vite-plus/test";
import { decoders } from "@/api/index.ts";
import { authorWords } from "./changeSet.ts";

// QA-2416 (R133): the authors of a change set and the passes that share a listener are cut (readers: caps.cap.test.ts) with no server bound; the words count the rest.
const author = (name: string) => ({ kind: "user" as const, id: `u-${name}`, name });

describe("staged-change authors past the cut", () => {
  it("counts the authors left out among the others", () => {
    const authors = decoders.withOmitted([author("Mira K."), author("Ana P.")], 3);
    expect(authorWords(authors)).toBe("Mira K., Ana P. and 3 others");
  });
  it("counts them when only one name was listed", () => {
    expect(authorWords(decoders.withOmitted([author("Mira K.")], 2))).toBe("Mira K. and 2 others");
  });
  it("is unchanged for a whole list", () => {
    expect(authorWords([author("Mira K."), author("Ana P.")])).toBe("Mira K. and Ana P.");
  });
});
