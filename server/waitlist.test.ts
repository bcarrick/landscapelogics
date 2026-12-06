import { beforeEach, describe, expect, it, vi } from "vitest";
import type { TrpcContext } from "./_core/context";
import { waitlist } from "../drizzle/schema";
import { WAITLIST_RATE_LIMIT } from "./waitlistRateLimit";

const mocks = vi.hoisted(() => ({
  getDb: vi.fn<() => Promise<unknown>>(),
  insert: vi.fn(),
  values: vi.fn(),
}));

// Every request uses this fake database: never write test signups to the shared DB.
vi.mock("./db", () => ({ getDb: mocks.getDb }));
import { appRouter } from "./routers";

let nextIp = 1;
function caller(ip = `203.0.113.${nextIp++}`) {
  return appRouter.createCaller({
    user: null,
    req: {
      socket: { remoteAddress: ip },
      headers: {},
    } as TrpcContext["req"],
    res: {} as TrpcContext["res"],
  });
}

beforeEach(() => {
  vi.clearAllMocks();
  mocks.getDb.mockResolvedValue({ insert: mocks.insert });
  mocks.insert.mockReturnValue({ values: mocks.values });
  mocks.values.mockReset().mockResolvedValue([]);
});

describe("public waitlist.join", () => {
  it("persists a trimmed, lowercase email and the chosen platform without auth", async () => {
    const result = await caller().waitlist.join({
      email: "  Hello+Launch@Example.COM  ",
      platform: "ios",
    });
    expect(result).toEqual({ status: "joined" });
    expect(mocks.insert).toHaveBeenCalledWith(waitlist);
    expect(mocks.values).toHaveBeenCalledWith({
      email: "hello+launch@example.com",
      platform: "ios",
    });
  });

  it.each(["ios", "android", "web"] as const)(
    "accepts platform %s",
    async platform => {
      await expect(
        caller().waitlist.join({ email: "launch@example.com", platform })
      ).resolves.toEqual({ status: "joined" });
    }
  );

  it("defaults omitted platform to web", async () => {
    await caller().waitlist.join({ email: "launch@example.com" });
    expect(mocks.values).toHaveBeenCalledWith({
      email: "launch@example.com",
      platform: "web",
    });
  });

  it.each([
    { email: "not-an-email", platform: "web" },
    { email: "   ", platform: "web" },
    { email: `${"a".repeat(310)}@example.com`, platform: "web" },
    { email: "launch@example.com", platform: "desktop" },
    {
      email: "launch@example.com",
      platform: "web",
      website: "x".repeat(2_049),
    },
    { email: 42, platform: "web" },
    { platform: "web" },
  ])("rejects invalid input without querying the database: %j", async input => {
    await expect(caller().waitlist.join(input as never)).rejects.toMatchObject({
      code: "BAD_REQUEST",
    });
    expect(mocks.getDb).not.toHaveBeenCalled();
  });

  it("silently accepts a filled honeypot without touching the DB", async () => {
    await expect(
      caller().waitlist.join({
        email: "bot@example.com",
        platform: "web",
        website: "https://spam.example",
      })
    ).resolves.toEqual({ status: "joined" });
    expect(mocks.getDb).not.toHaveBeenCalled();
  });

  it("allows an empty or whitespace-only honeypot and never stores it", async () => {
    await caller().waitlist.join({
      email: "launch@example.com",
      platform: "android",
      website: "  ",
    });
    expect(mocks.values).toHaveBeenCalledWith({
      email: "launch@example.com",
      platform: "android",
    });
  });

  it.each([
    { code: "ER_DUP_ENTRY" },
    { errno: 1062 },
    { cause: { code: "ER_DUP_ENTRY" } },
    { cause: { cause: { errno: 1062 } } },
  ])(
    "handles a DB-enforced duplicate without updates or reads: %j",
    async error => {
      mocks.values.mockRejectedValueOnce(error);
      await expect(
        caller().waitlist.join({ email: "launch@example.com", platform: "ios" })
      ).resolves.toEqual({ status: "already_joined" });
      expect(mocks.insert).toHaveBeenCalledTimes(1);
      expect(mocks.values).toHaveBeenCalledTimes(1);
    }
  );

  it("lets the unique constraint arbitrate concurrent normalized duplicates", async () => {
    const emails = new Set<string>();
    mocks.values.mockImplementation(async ({ email }: { email: string }) => {
      if (emails.has(email)) throw { cause: { code: "ER_DUP_ENTRY" } };
      emails.add(email);
      return [];
    });
    const results = await Promise.all([
      caller().waitlist.join({ email: " Race@Example.COM ", platform: "ios" }),
      caller().waitlist.join({
        email: "race@example.com",
        platform: "android",
      }),
    ]);
    expect(results.map(result => result.status).sort()).toEqual([
      "already_joined",
      "joined",
    ]);
    expect(emails.size).toBe(1);
  });

  it("does not mask unrelated SQL errors or disclose their details", async () => {
    mocks.values.mockRejectedValueOnce(
      new Error("private SQL and submitted email")
    );
    await expect(
      caller().waitlist.join({ email: "launch@example.com", platform: "web" })
    ).rejects.toMatchObject({
      code: "INTERNAL_SERVER_ERROR",
      message: "Unable to join the waitlist right now. Please try again.",
    });
  });

  it("fails honestly when no database is available", async () => {
    mocks.getDb.mockResolvedValueOnce(null);
    await expect(
      caller().waitlist.join({ email: "launch@example.com", platform: "web" })
    ).rejects.toMatchObject({ code: "INTERNAL_SERVER_ERROR" });
    expect(mocks.insert).not.toHaveBeenCalled();
  });

  it("rate-limits repeated submissions before additional database writes", async () => {
    const client = caller();
    for (let i = 0; i < WAITLIST_RATE_LIMIT; i++) {
      await client.waitlist.join({
        email: "launch@example.com",
        platform: "web",
      });
    }
    await expect(
      client.waitlist.join({ email: "launch@example.com", platform: "web" })
    ).rejects.toMatchObject({ code: "TOO_MANY_REQUESTS" });
    expect(mocks.values).toHaveBeenCalledTimes(WAITLIST_RATE_LIMIT);
  });

  it("counts invalid input against the same rate limit", async () => {
    const client = caller();
    for (let i = 0; i < WAITLIST_RATE_LIMIT; i++) {
      await expect(
        client.waitlist.join({ email: "invalid", platform: "web" })
      ).rejects.toMatchObject({ code: "BAD_REQUEST" });
    }
    await expect(
      client.waitlist.join({ email: "launch@example.com", platform: "web" })
    ).rejects.toMatchObject({ code: "TOO_MANY_REQUESTS" });
    expect(mocks.getDb).not.toHaveBeenCalled();
  });

  it("exposes no public waitlist list or read procedure", () => {
    expect(
      Object.keys(appRouter._def.procedures).filter(path =>
        path.startsWith("waitlist.")
      )
    ).toEqual(["waitlist.join"]);
  });
});
