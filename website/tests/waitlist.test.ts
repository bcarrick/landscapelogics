import { describe, expect, it, vi } from "vitest";
import { createElement } from "react";
import { renderToStaticMarkup } from "react-dom/server";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import {
  joinWaitlist,
  WaitlistError,
  type WaitlistWriter,
} from "../client/src/lib/waitlist";
import LaunchDialog from "../client/src/components/LaunchDialog";

const root = resolve(import.meta.dirname, "..");

function writer(result: "created" | "exists" = "created") {
  return vi.fn<WaitlistWriter>().mockResolvedValue(result);
}

describe("joining the launch list", () => {
  it("stores a trimmed, lowercase email and the chosen platform", async () => {
    const write = writer();
    await expect(
      joinWaitlist({ email: "  Hello+Launch@Example.COM  ", platform: "ios" }, write)
    ).resolves.toEqual({ status: "joined" });
    expect(write).toHaveBeenCalledWith("hello+launch@example.com", "ios");
  });

  it.each(["ios", "android", "web"] as const)("accepts platform %s", async platform => {
    const write = writer();
    await joinWaitlist({ email: "launch@example.com", platform }, write);
    expect(write).toHaveBeenCalledWith("launch@example.com", platform);
  });

  it("defaults an omitted platform to web", async () => {
    const write = writer();
    await joinWaitlist({ email: "launch@example.com" }, write);
    expect(write).toHaveBeenCalledWith("launch@example.com", "web");
  });

  it("reports a repeat signup without changing the original entry", async () => {
    await expect(
      joinWaitlist({ email: "launch@example.com" }, writer("exists"))
    ).resolves.toEqual({ status: "already_joined" });
  });

  it.each([
    { email: "not-an-email", platform: "web" },
    { email: "   ", platform: "web" },
    { email: `${"a".repeat(250)}@example.com`, platform: "web" },
    { email: "launch@example.com", platform: "desktop" },
    { email: "launch@example.com", platform: "web", website: "x".repeat(2_049) },
    { email: 42, platform: "web" },
    { platform: "web" },
  ])("rejects invalid input without writing anything: %j", async input => {
    const write = writer();
    await expect(joinWaitlist(input as never, write)).rejects.toBeInstanceOf(WaitlistError);
    expect(write).not.toHaveBeenCalled();
  });

  it("answers bots that fill the hidden field as if they joined, and stores nothing", async () => {
    const write = writer();
    await expect(
      joinWaitlist({ email: "bot@example.com", website: "https://spam.example" }, write)
    ).resolves.toEqual({ status: "joined" });
    expect(write).not.toHaveBeenCalled();
  });

  it("never shows Firebase's own error text", async () => {
    const write = vi
      .fn<WaitlistWriter>()
      .mockRejectedValue(new Error("projects/landscape-logics: launch@example.com unavailable"));
    const error = await joinWaitlist({ email: "launch@example.com" }, write).catch(e => e);
    expect(error).toBeInstanceOf(WaitlistError);
    expect(error.message).toBe("Unable to join the launch list right now. Please try again.");
  });
});

describe("the signup form", () => {
  it("renders without loading Firebase", () => {
    const html = renderToStaticMarkup(
      createElement(LaunchDialog, {
        open: true,
        onOpenChange: () => {},
        restoreFocus: () => {},
        write: writer(),
      })
    );
    expect(typeof html).toBe("string");
  });

  it("loads Firebase only when someone submits", () => {
    const dialog = readFileSync(resolve(root, "client/src/components/LaunchDialog.tsx"), "utf8");
    expect(dialog).not.toMatch(/^import .*firebase/m);
    expect(dialog).toContain('import("@/lib/firebaseWaitlist")');
  });

  it("writes to the landscape-logics Firebase project's waitlist collection", () => {
    const source = readFileSync(resolve(root, "client/src/lib/firebaseWaitlist.ts"), "utf8");
    expect(source).toContain('projectId: "landscape-logics"');
    expect(source).toContain('doc(firestore(), "waitlist", email)');
  });
});

describe("the way into the app", () => {
  it("sends Log in and Open the app to app.landscapelogics.com", async () => {
    const { default: Home } = await import("../client/src/pages/Home");
    const { ThemeProvider } = await import("../client/src/contexts/ThemeContext");
    const html = renderToStaticMarkup(
      createElement(ThemeProvider, { defaultTheme: "light", switchable: true }, createElement(Home))
    );
    expect(html).toContain('href="https://app.landscapelogics.com"');
    expect(html).toContain(">Log in<");
    expect(html).toContain("Open the app");
  });
});
