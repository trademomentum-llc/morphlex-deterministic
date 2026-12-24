import { Hono } from "hono";
import type { HttpBindings } from "@hono/node-server";
import app from "./server/app";

// Vercel detects this supported Hono entry and routes requests through one
// function. The implementation stays outside api/ to avoid per-file functions.
export default app satisfies Hono<{ Bindings: HttpBindings }>;
