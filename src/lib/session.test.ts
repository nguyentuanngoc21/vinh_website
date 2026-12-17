import { describe, expect, it } from "vitest";
import { isSessionRevoked } from "./session";

describe("isSessionRevoked", () => {
  const resetAt = "2026-12-15T03:00:00.000Z";
  const resetMs = Date.parse(resetAt);

  it("accepts every cookie when the account was never revoked", () => {
    expect(isSessionRevoked(0, null)).toBe(false);
    expect(isSessionRevoked(resetMs - 1, undefined)).toBe(false);
  });

  it("rejects cookies signed before the password reset", () => {
    expect(isSessionRevoked(resetMs - 1, resetAt)).toBe(true);
  });

  it("rejects old cookies that predate issuedAt (decoded as 0)", () => {
    expect(isSessionRevoked(0, resetAt)).toBe(true);
  });

  it("accepts the cookie issued right after the reset", () => {
    expect(isSessionRevoked(resetMs, resetAt)).toBe(false);
    expect(isSessionRevoked(resetMs + 5, resetAt)).toBe(false);
  });
});
