import { randomUUID } from "node:crypto";
import { inArray } from "drizzle-orm";
import { describe, expect, it } from "vitest";
import { analyzeMorphlex } from "@contracts/morphlexParser";
import { users } from "@db/schema";
import { getDb } from "./connection";
import { createSavedAnalysis, deleteSavedAnalysis, listSavedAnalyses } from "./savedAnalyses";

const runIntegration = process.env.RUN_DB_INTEGRATION === "1";

describe.skipIf(!runIntegration)("saved analysis database integration", () => {
  it("creates, reads, ownership-scopes, and deletes a saved analysis", async () => {
    const db = getDb();
    const userIds: number[] = [];
    const suffix = randomUUID();

    try {
      const [owner] = await db
        .insert(users)
        .values({ unionId: `morphlex-integration-owner-${suffix}`, name: "Integration owner" })
        .$returningId();
      const [otherUser] = await db
        .insert(users)
        .values({ unionId: `morphlex-integration-other-${suffix}`, name: "Integration other user" })
        .$returningId();
      userIds.push(owner.id, otherUser.id);

      const transcript = "Build a client portal and add login. Do not add a sidebar.";
      const saved = await createSavedAnalysis({
        userId: owner.id,
        title: "Integration client portal",
        transcript,
        analysis: analyzeMorphlex(transcript),
      });

      expect(saved.transcript).toBe(transcript);
      expect(saved.analysis.handoff.objective).toBe("Build a client portal");
      expect((await listSavedAnalyses(owner.id)).map((item) => item.id)).toContain(saved.id);
      expect((await listSavedAnalyses(otherUser.id)).map((item) => item.id)).not.toContain(saved.id);
      expect(await deleteSavedAnalysis(otherUser.id, saved.id)).toBe(false);
      expect((await listSavedAnalyses(owner.id)).map((item) => item.id)).toContain(saved.id);
      expect(await deleteSavedAnalysis(owner.id, saved.id)).toBe(true);
      expect((await listSavedAnalyses(owner.id)).map((item) => item.id)).not.toContain(saved.id);
    } finally {
      if (userIds.length > 0) await db.delete(users).where(inArray(users.id, userIds));
    }
  }, 30_000);
});
