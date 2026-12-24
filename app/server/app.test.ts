import { afterEach, describe, expect, it, vi } from "vitest";
import app from "./app";

describe("serverless Hono entry", () => {
  afterEach(() => {
    vi.restoreAllMocks();
  });
  it("returns a null session without authentication", async () => {
    const response = await app.request(
      "/api/trpc/auth.me?input=%7B%22json%22%3Anull%7D",
    );
    expect(response.status).toBe(200);
    expect(response.headers.get("content-type")).toContain("application/json");
    expect(await response.json()).toEqual({ result: { data: { json: null } } });
  });

  it("keeps private library procedures authenticated", async () => {
    const response = await app.request(
      "/api/trpc/morphlex.list?input=%7B%22json%22%3Anull%7D",
    );
    expect(response.status).toBe(401);
  });

  it("returns JSON for unknown API routes", async () => {
    const response = await app.request("/api/not-a-route");
    expect(response.status).toBe(404);
    expect(await response.json()).toEqual({ error: "Not Found" });
  });

  it("starts OAuth with a server-generated state cookie", async () => {
    const response = await app.request("/api/oauth/start", {
      headers: { host: "localhost:3000" },
    });

    expect(response.status).toBe(302);
    const location = new URL(response.headers.get("location")!);
    expect(location.pathname).toBe("/api/oauth/authorize");
    expect(location.searchParams.get("state")?.length).toBeGreaterThan(20);
    const stateCookie = response.headers.get("set-cookie") ?? "";
    expect(stateCookie).toContain("HttpOnly");
    expect(stateCookie).toContain("SameSite=Lax");
    expect(stateCookie).toContain("Max-Age=600");
  });

  it("uses the forwarded HTTPS origin for the OAuth callback", async () => {
    const response = await app.request("http://internal:3000/api/oauth/start", {
      headers: {
        host: "internal:3000",
        "x-forwarded-host": "preview.example.com",
        "x-forwarded-proto": "https",
      },
    });

    const location = new URL(response.headers.get("location")!);
    expect(location.searchParams.get("redirect_uri")).toBe(
      "https://preview.example.com/api/oauth/callback",
    );
  });

  it("rejects an OAuth callback without the browser's state cookie", async () => {
    vi.spyOn(globalThis, "fetch").mockRejectedValue(new Error("Unexpected token exchange"));
    const state = Buffer.from("https://example.com/api/oauth/callback").toString("base64");

    const response = await app.request(
      `/api/oauth/callback?code=test-code&state=${encodeURIComponent(state)}`,
    );

    expect(response.status).toBe(400);
    expect(await response.json()).toEqual({ error: "Invalid OAuth state" });
  });
});
