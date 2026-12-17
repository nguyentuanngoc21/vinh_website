import { describe, expect, it } from "vitest";
import { vnDatePrefix } from "./zalopay";

describe("vnDatePrefix", () => {
  it("uses the Vietnam date, not UTC, before 7am VN time", () => {
    // 2026-12-14 18:30 UTC = 2026-12-15 01:30 giờ Việt Nam
    expect(vnDatePrefix(new Date("2026-12-14T18:30:00Z"))).toBe("261215");
  });

  it("keeps the same day later in the VN day", () => {
    expect(vnDatePrefix(new Date("2026-12-15T10:00:00Z"))).toBe("261215");
  });

  it("rolls the year at VN midnight", () => {
    expect(vnDatePrefix(new Date("2026-12-31T17:00:00Z"))).toBe("270101");
  });
});
