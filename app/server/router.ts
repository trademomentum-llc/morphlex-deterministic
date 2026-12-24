import { createRouter, publicQuery } from "./middleware";
import { morphlexRouter } from "./morphlexRouter";
import { authRouter } from "./auth-router";

export const appRouter = createRouter({
  ping: publicQuery.query(() => ({ ok: true, ts: Date.now() })),
  auth: authRouter,
  morphlex: morphlexRouter,
});

export type AppRouter = typeof appRouter;
