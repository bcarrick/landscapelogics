import { z } from "zod";

export type Platform = "ios" | "android" | "web";
export type JoinStatus = "joined" | "already_joined";

// The launch list lives in Firestore on Landscape Logics' own Firebase project (landscape-logics), at
// waitlist/{lowercase email}. Its rule is in the app repo's apps/web/firestore.rules: anyone may create an entry
// with exactly these fields, nobody may read, change or delete one from a browser. Creating an entry that already
// exists counts as a change, so Firestore refuses it, and that refusal is how a repeat signup is recognised.
export const waitlistInput = z.object({
  email: z.string().trim().toLowerCase().max(254).email(),
  platform: z.enum(["ios", "android", "web"]).default("web"),
  website: z.string().max(2_048).optional(),
});

export type WaitlistInput = z.input<typeof waitlistInput>;

/** Writes one entry; resolves "created", or "exists" when Firestore refused it because the email is already listed. */
export type WaitlistWriter = (
  email: string,
  platform: Platform
) => Promise<"created" | "exists">;

export class WaitlistError extends Error {}

export async function joinWaitlist(
  input: WaitlistInput,
  write: WaitlistWriter
): Promise<{ status: JoinStatus }> {
  const parsed = waitlistInput.safeParse(input);
  if (!parsed.success) {
    throw new WaitlistError("Please enter a valid email address.");
  }
  // Plausible success for bots, but never store the honeypot or the email.
  if (parsed.data.website?.trim()) return { status: "joined" };
  try {
    const result = await write(parsed.data.email, parsed.data.platform);
    return { status: result === "exists" ? "already_joined" : "joined" };
  } catch {
    // Never show Firebase's own error text, which can name the project or the submitted email.
    throw new WaitlistError(
      "Unable to join the launch list right now. Please try again."
    );
  }
}
