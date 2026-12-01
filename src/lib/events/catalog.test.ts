import { describe, expect, it } from "vitest";
import { isEventClosed } from "./catalog";

describe("event closure", () => {
  const now = Date.parse("2026-12-01T00:00:00Z");
  it("closes at the exact end time", () => {
    expect(isEventClosed({ endsAt: new Date(now).toISOString() }, now)).toBe(true);
    expect(isEventClosed({ endsAt: new Date(now + 1).toISOString() }, now)).toBe(false);
  });
  it("keeps archived events closed even if their schedule is changed", () => {
    expect(isEventClosed({ archivedAt: "2026-11-30T00:00:00Z", endsAt: "2099-01-01T00:00:00Z" }, now)).toBe(true);
  });
});
