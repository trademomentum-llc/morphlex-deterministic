import { serve } from "@hono/node-server";
import app from "./app";
import { env } from "./lib/env";
import { log } from "./lib/logger";
import { serveStaticFiles } from "./lib/vite";

// Kimi and standalone Node hosting use a long-lived server. Vercel instead
// imports the same Hono application through the root index.ts entry point.
if (env.isProduction) {
  serveStaticFiles(app);
  const port = parseInt(process.env.PORT || "3000");
  serve({ fetch: app.fetch, port }, () => {
    log.info(`Server running on http://localhost:${port}/`);
  });
}

export default app;
