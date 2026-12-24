import { and, desc, eq } from "drizzle-orm";
import { savedAnalyses, type SavedAnalysis } from "@db/schema";
import type { MorphlexAnalysis } from "@contracts/morphlex";
import { getDb } from "./connection";

export async function listSavedAnalyses(userId: number): Promise<SavedAnalysis[]> {
  return getDb()
    .select()
    .from(savedAnalyses)
    .where(eq(savedAnalyses.userId, userId))
    .orderBy(desc(savedAnalyses.createdAt))
    .limit(100);
}

export async function createSavedAnalysis(data: {
  userId: number;
  title: string;
  transcript: string;
  analysis: MorphlexAnalysis;
}): Promise<SavedAnalysis> {
  const [{ id }] = await getDb().insert(savedAnalyses).values(data).$returningId();
  const rows = await getDb()
    .select()
    .from(savedAnalyses)
    .where(and(eq(savedAnalyses.id, id), eq(savedAnalyses.userId, data.userId)))
    .limit(1);
  const saved = rows.at(0);
  if (!saved) throw new Error("Saved analysis could not be read back after creation.");
  return saved;
}

export async function deleteSavedAnalysis(userId: number, id: number): Promise<boolean> {
  const existing = await getDb()
    .select({ id: savedAnalyses.id })
    .from(savedAnalyses)
    .where(and(eq(savedAnalyses.id, id), eq(savedAnalyses.userId, userId)))
    .limit(1);
  if (!existing.at(0)) return false;
  await getDb()
    .delete(savedAnalyses)
    .where(and(eq(savedAnalyses.id, id), eq(savedAnalyses.userId, userId)));
  return true;
}
