import { TRPCError } from "@trpc/server";
import { z } from "zod";
import { analyzeMorphlex } from "@contracts/morphlexParser";
import { parseRuns } from "@db/schema";
import { createRouter, authedQuery, publicQuery } from "./middleware";
import { getDb } from "./queries/connection";
import { createSavedAnalysis, deleteSavedAnalysis, listSavedAnalyses } from "./queries/savedAnalyses";
import { log } from "./lib/logger";

const sourceInput = z
  .string()
  .trim()
  .min(1, "Say or write a request before running the lexer.")
  .max(4_000, "Keep a spoken request at or below 4,000 characters.");

export const morphlexRouter = createRouter({
  analyze: publicQuery
    .input(z.object({ source: sourceInput }))
    .mutation(async ({ input }) => {
      const startedAt = performance.now();
      const analysis = analyzeMorphlex(input.source);
      const durationMs = Math.max(1, Math.round(performance.now() - startedAt));
      let telemetryRecorded = false;

      try {
        await getDb().insert(parseRuns).values({
          status: analysis.valid ? "valid" : "invalid",
          inputLength: input.source.length,
          tokenCount: analysis.tokens.length,
          statementCount: analysis.clauses.length,
          durationMs,
        });
        telemetryRecorded = true;
      } catch (error) {
        // Public analysis remains available when anonymous telemetry is unavailable.
        log.warn("parse telemetry unavailable", {
          error: error instanceof Error ? error.message : "Unknown database error",
        });
      }

      return { ...analysis, durationMs, telemetryRecorded };
    }),

  save: authedQuery
    .input(z.object({ source: sourceInput, title: z.string().trim().max(160).optional() }))
    .mutation(async ({ ctx, input }) => {
      // Recompute on the server; clients cannot persist an analysis that differs from its transcript.
      const analysis = analyzeMorphlex(input.source);
      return createSavedAnalysis({
        userId: ctx.user.id,
        title: input.title || analysis.handoff.title,
        transcript: input.source,
        analysis,
      });
    }),

  list: authedQuery.query(({ ctx }) => listSavedAnalyses(ctx.user.id)),

  remove: authedQuery
    .input(z.object({ id: z.number().int().positive() }))
    .mutation(async ({ ctx, input }) => {
      const removed = await deleteSavedAnalysis(ctx.user.id, input.id);
      if (!removed) {
        throw new TRPCError({ code: "NOT_FOUND", message: "This saved analysis is no longer available." });
      }
      return { ok: true as const };
    }),
});
