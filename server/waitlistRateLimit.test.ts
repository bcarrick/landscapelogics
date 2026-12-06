import { describe, expect, it } from "vitest";
import type { Request } from "express";
import {
  createWaitlistRateLimiter,
  waitlistClientIp,
} from "./waitlistRateLimit";

describe("waitlist rate limiting", () => {
  it("isolates peer IPs and resets each fixed window", () => {
    let time = 1_000;
    const allow = createWaitlistRateLimiter({
      maxRequests: 2,
      windowMs: 100,
      now: () => time,
    });
    expect(allow("192.0.2.1")).toBe(true);
    expect(allow("192.0.2.1")).toBe(true);
    expect(allow("192.0.2.1")).toBe(false);
    expect(allow("192.0.2.2")).toBe(true);
    time = 1_100;
    expect(allow("192.0.2.1")).toBe(true);
  });

  it("bounds map capacity without evicting active quotas and reclaims expired entries", () => {
    let time = 0;
    const allow = createWaitlistRateLimiter({
      maxRequests: 1,
      maxEntries: 2,
      windowMs: 100,
      now: () => time,
    });
    expect(allow("192.0.2.1")).toBe(true);
    expect(allow("192.0.2.2")).toBe(true);
    for (let i = 3; i < 100; i++) expect(allow(`192.0.2.${i}`)).toBe(false);
    expect(allow("192.0.2.1")).toBe(false);
    time = 100;
    expect(allow("192.0.2.3")).toBe(true);
    expect(allow("192.0.2.4")).toBe(true);
    expect(allow("192.0.2.5")).toBe(false);
  });

  it("ignores forwarded headers and Express req.ip, even when they change", () => {
    const req = {
      socket: { remoteAddress: "192.0.2.10" },
      ip: "198.51.100.1",
      headers: {
        "x-forwarded-for": "198.51.100.2",
        "x-real-ip": "198.51.100.3",
      },
    } as unknown as Request;
    const allow = createWaitlistRateLimiter({ maxRequests: 1 });
    expect(waitlistClientIp(req)).toBe("192.0.2.10");
    expect(allow(waitlistClientIp(req))).toBe(true);
    req.headers["x-forwarded-for"] = "198.51.100.99";
    expect(allow(waitlistClientIp(req))).toBe(false);
  });

  it("normalizes IPv4-mapped IPv6 and uses one fallback bucket for missing or invalid IPs", () => {
    const req = (remoteAddress?: string) =>
      ({ socket: { remoteAddress } }) as Request;
    expect(waitlistClientIp(req("::ffff:192.0.2.1"))).toBe("192.0.2.1");
    expect(waitlistClientIp(req("2001:DB8::1"))).toBe("2001:db8::1");
    expect(waitlistClientIp(req())).toBe("unknown");
    expect(waitlistClientIp(req("arbitrary-value"))).toBe("unknown");
  });
});
