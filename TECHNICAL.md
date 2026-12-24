# Morphlex Technical Notes

## Stack
React 19, TypeScript, Vite, React Router, Hono, tRPC 11, SuperJSON, Drizzle ORM, MySQL/TiDB, Kimi OAuth, Web Speech API, Three.js, Vitest, and vite-plugin-pwa. Space Grotesk and IBM Plex Mono are bundled locally through Fontsource.

## Production architecture
1. `server/app.ts` defines the Hono application, tRPC endpoints, OAuth callback, and logging. `server/boot.ts` adds `dist/public` static serving and the standalone Node listener. Root `index.ts` exports the same application for Vercel Functions; `api/index.ts` is its single function bridge, and `vercel.json` rewrites nested `/api/*` requests to it.
2. The lab calls `morphlex.analyze` with a 1–4,000 character source string.
3. The server runs the deterministic analyzer and returns tokens, clauses, frame, handoff, diagnostics, statistics, duration, and telemetry status.
4. Telemetry attempts an anonymous `parse_runs` insert. Telemetry failure does not block public analysis.
5. Authenticated users may save an analysis. The server recomputes it from the transcript before insertion.
6. Library list/delete procedures always include the context user ID in their database predicates.
7. The PWA service worker precaches static assets, handles HTML navigations network-first, and excludes `/api/` navigations so API/OAuth requests reach the server.

## Analyzer contract
Grammar version: `spoken-intent-0.1`.

The tokenizer uses Unicode-aware word/punctuation matching, normalizes smart apostrophes for analysis, and retains original lexemes plus exact JavaScript string offsets and one-based line/column locations. Clause segmentation handles sentence boundaries, sequential action verbs, polite commands ending in `?`, conjunctions, and standalone constraint clauses. Analysis is deterministic: identical source produces identical output.

The implementation intentionally uses a limited rule vocabulary. Unknown language remains a term or clarification issue; it is not sent to a model for hidden completion.

## Data model
- `users`: platform identity and role.
- `morphlex_saved_analyses`: user ID, title, transcript, complete JSON analysis, and timestamps. User deletion cascades to saved analyses.
- `parse_runs`: status, input length, token count, clause count, duration, and timestamp only.

Application data access uses Drizzle. Saved creation performs a read-back. Lists are newest-first and capped at 100. Deletes first verify ownership and then delete with an ownership-scoped predicate.

## Authentication and privacy
The supplied Kimi OAuth flow is retained. Session discovery returns `null` for a signed-out visitor to avoid expected 401 console noise; save/list/delete/logout remain protected. Browser speech recognition is optional and browser-managed. Typed input follows the same tRPC analysis path.

No transcript is written to anonymous telemetry. The public lab displays telemetry status and explicit-save behavior. Saved transcripts belong to the authenticated account and are not a substitute for localStorage persistence.

## Frontend states and routes
- `/`: concept and interactive narrative.
- `/lab`: editor, examples, speech fallback, four analysis views, copy/export, and save.
- `/library`: session/loading/error/signed-out/empty/search/detail/delete states.
- `/login`: supplied Kimi OAuth entry.
- `*`: not-found route.

JSON export contains the complete analysis, including original transcript, offsets, frame, and handoff. Clipboard failures surface an error instead of reporting false success.

## Build and operations
```bash
npm run dev
npm run lint
npx tsc -b --force
npm test
RUN_DB_INTEGRATION=1 npm test
npm run build
npm start
```

The production build creates `dist/public` and bundles the server to `dist/boot.js`. The Dockerfile runs that server. The build command explicitly prefixes the local `node_modules` path for server bundling, so clean preview and Vercel builds do not depend on a caller-supplied `NODE_PATH`. Environment credentials remain server-side and are never printed or committed.

## 3D and interaction architecture
- `src/components/MorphlexScene.tsx` is lazy-loaded on the home page. It uses 43 scene entities, approximately 57k triangles, seeded placement, physical glass materials, and one shared 18-second animation clock. Rendering targets 30 FPS while active and 4 FPS while paused. `window.__seek(t)` provides deterministic frame capture; the `?capture=1` path disables continuous animation.
- The four pipeline controls remap the same token family into waveform, helix, frame, and handoff formations. Pointer drag and named left/right/reset controls provide equivalent rotation paths. Reduced-motion starts paused, WebGL preflight selects a static CSS fallback without console errors, and all scene resources are disposed on unmount.
- `src/components/TokenTopology.tsx` renders up to 24 actual response tokens on desktop and 14 on compact screens. Category filters and token selection expose normalized text, UTF-16 offsets, and one-based line/column locations. The exact-list view remains available.

## Verification log — 2026-12-24
- ESLint, forced TypeScript, ten parser/serverless tests, and the production build passed. The initial app chunk is approximately 434 kB; the lazy Three.js chunk is approximately 498 kB before gzip.
- Sixteen route/viewport checks at 375, 430, 1024, and 1440px passed with no page overflow, undersized visible controls, console errors, failed requests, or HTTP error responses.
- Scene stage switching, pause/resume, rotation, drag, compact token filtering, exact token inspection, mobile navigation, and reduced-motion behavior passed in a real browser.
- Deterministic capture at t=0 and t=18 was pixel-identical. The scene reported 85 draw calls, 57,338 triangles, and 43 entities.
- Unsupported-WebGL preflight displayed the static fallback with zero console errors.
- Vercel CLI 69.8.0 local runtime served the 3D frontend and nested API rewrite; custom analysis and token selection completed with zero console errors or failed requests.

## Verification log — 2026-12-23
- Vercel compatibility relocation: ESLint and forced TypeScript checks passed; parser plus serverless suites passed 10/10 tests, with the opt-in database integration test separately skipped.
- Production build passed from `server/boot.ts`, and the standalone Node server returned the frontend, direct `/lab` route, manifest, service worker, and signed-out session response correctly.
- Vercel CLI 69.8.0 local runtime served the SPA and shared Hono API. Public analysis returned the expected handoff; private list returned 401; unknown API routes returned JSON 404.
- Real browser verification against Vercel local runtime completed the custom lexer flow with zero console errors and zero failed requests.
- Authenticated Vercel deployment requires production environment variables and an OAuth callback registered for the deployment domain; no public deployment was performed here.

## Verification log — 2026-12-07
- ESLint: passed with no findings.
- Forced fresh TypeScript project check: passed.
- Parser suite: 7/7 passed, including offsets, smart apostrophes, polite commands, sequential tasks, constraints, ambiguity, and determinism.
- Real database integration: 1/1 passed with ownership isolation and cleanup; combined suite 8/8 passed.
- Production build: passed; manifest, registration script, service worker, and Workbox bundle generated.
- Production HTTP: home/manifest/service worker returned 200; private list/save returned 401 without a session; empty analysis returned 400.
- Live analysis returned the expected objective, three tasks, one constraint, 19 tokens, and `telemetryRecorded: true`.
- Real browser authenticated flow: saved list after reload, search/no-results, expanded detail, copy affordance, two-step delete, new save, and library refresh passed. Test fixtures were deleted.
- Browser fallback: denied microphone permission displayed a typed-input alternative.
- Clean-session production browser verification covered all four routes at 375×844, 430×932, 1024×900, and 1440×1000: 16/16 combinations had no document-level horizontal overflow and no visible button/link target below 44px.
- Final browser pass had zero console errors, page errors, failed requests, or HTTP error responses. Mobile navigation opened, routed, and closed correctly; signed-out session discovery returned HTTP 200 with `null`.
- PWA verification returned manifest HTTP 200, an activated/controlling service worker, and JSON rather than an HTML fallback for both fetched and directly navigated API requests. Generated service-worker inspection confirmed no precached HTML fallback.
- Desktop and phone screenshots were visually inspected after the final build.
- Dependency review removed all critical and high advisories. Remaining moderate advisories are in development/build toolchain paths whose automatic fixes require breaking downgrades; no forced fix was applied.

## Known limits
- Interactive third-party OAuth requires a real user account and was not automated; authenticated application behavior was exercised with a short-lived test session using the platform's own JWT signer.
- Speech recognition varies by browser and permission policy; typing is always available.
- Rule coverage is intentionally narrow and versioned rather than presented as general natural-language understanding.
