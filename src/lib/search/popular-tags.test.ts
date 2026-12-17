import { describe, expect, it } from "vitest";
import { countTags } from "./popular-tags";

describe("countTags", () => {
  it("counts each book once per tag and sorts by usage", () => {
    expect(
      countTags([{ tags: ["Hệ thống", "Xuyên không"] }, { tags: ["Xuyên không", "Xuyên không"] }, { tags: [] }])
    ).toEqual([
      { tag: "Xuyên không", count: 2 },
      { tag: "Hệ thống", count: 1 },
    ]);
  });

  it("merges different casing under the most used spelling", () => {
    expect(countTags([{ tags: ["ma vương"] }, { tags: ["Ma vương"] }, { tags: ["Ma vương"] }])).toEqual([
      { tag: "Ma vương", count: 3 },
    ]);
  });
});
