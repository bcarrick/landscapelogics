import { TRPCError } from "@trpc/server";
import { z } from "zod";
import { waitlist } from "../drizzle/schema";
import { publicProcedure, router } from "./_core/trpc";
import { getDb } from "./db";
import {
  createWaitlistRateLimiter,
  waitlistClientIp,
} from "./waitlistRateLimit";

const allowJoin = createWaitlistRateLimiter();

// Drizzle wraps mysql2 failures in `cause`. Check only duplicate-key errors,
// never turn unrelated database failures into a successful signup.
function isDuplicateEntry(error: unknown): boolean {
  const seen = new Set<unknown>();
  while (error && typeof error === "object" && !seen.has(error)) {
    seen.add(error);
    const dbError = error as {
      code?: unknown;
      errno?: unknown;
      cause?: unknown;
    };
    if (dbError.code === "ER_DUP_ENTRY" || dbError.errno === 1062) return true;
    error = dbError.cause;
  }
  return false;
}

export const waitlistRouter = router({
  join: publicProcedure
    // Run before input parsing so invalid input and honeypots also use quota.
    .use(({ ctx, next }) => {
      if (!allowJoin(waitlistClientIp(ctx.req))) {
        throw new TRPCError({
          code: "TOO_MANY_REQUESTS",
          message: "Too many attempts. Please try again in 15 minutes.",
        });
      }
      return next();
    })
    .input(
      z.object({
        email: z.string().trim().toLowerCase().max(320).email(),
        platform: z.enum(["ios", "android", "web"]).default("web"),
        website: z.string().max(2_048).optional(),
      })
    )
    .mutation(async ({ input }) => {
      // Plausible success for bots, but never persist the honeypot or email.
      if (input.website?.trim()) return { status: "joined" } as const;

      try {
        const db = await getDb();
        if (!db) throw new Error("Database unavailable");
        // A unique email constraint handles concurrent joins atomically. There
        // is no preflight read or duplicate update: the original row stays put.
        await db.insert(waitlist).values({
          email: input.email,
          platform: input.platform,
        });
        return { status: "joined" } as const;
      } catch (error) {
        if (isDuplicateEntry(error))
          return { status: "already_joined" } as const;
        // Do not expose SQL, credentials, or submitted email in client errors.
        throw new TRPCError({
          code: "INTERNAL_SERVER_ERROR",
          message: "Unable to join the waitlist right now. Please try again.",
        });
      }
    }),
});
