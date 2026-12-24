import { describe, expect, it } from "vitest";
import app from "./app";

describe("serverless Hono entry", () => {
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
});
