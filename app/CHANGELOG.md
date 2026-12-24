# Changelog

## 1.0.1 — 2026-12-23

### Vercel compatibility
- Moved shared backend implementation from root `api/` to `server/` so Vercel no longer misinterprets internal modules as separate functions.
- Added root `index.ts` as the supported Hono entry and `vercel.json` for the frontend output and SPA routing.
- Preserved the standalone Node/Kimi path through `server/boot.ts` and `dist/boot.js`.
- Added three serverless request regressions; parser and serverless suites now contain ten passing tests.
- Verified the Vercel local runtime end to end in a real browser with no console errors or failed requests.

## 1.0.0 — 2026-12-07

### Product
- Reframed Morphlex as a natural spoken-language lexer for vibe coders and human–agent collaboration.
- Replaced the obsolete Jasterish formal-language demonstration with a deterministic spoken-intent analyzer.
- Added the editorial concept site, interactive semantic pipeline, human/agent bridge, and explicit design principles.
- Added transparent labeling that the demonstrator uses rules, not an LLM, and does not execute tasks.

### Analyzer
- Added Unicode-aware tokenization with exact source offsets and line/column locations.
- Added pragmatic token categories, clause segmentation, intent frames, agent handoffs, and diagnostics.
- Added extraction of actions, deliverables, constraints, preferences, technologies, acceptance checks, and open questions.
- Fixed polite question-form commands, sequential action extraction, smart-apostrophe constraints, and multiword `do not` classification.
- Added seven parser regression tests.

### Full-stack application
- Added public tRPC analysis with validation, duration measurement, and anonymous telemetry.
- Added Kimi-authenticated save/list/delete procedures and server-side recomputation before persistence.
- Added ownership-scoped Drizzle queries, saved-analysis read-back, newest-first library reads, and permanent deletion.
- Reconciled the existing MySQL/TiDB schema without dropping tables or data.
- Added an opt-in real-database integration test for CRUD and cross-user isolation.

### Frontend
- Added spoken/typed input with browser speech-recognition fallback.
- Added examples, clear/reset, keyboard execution, stale-result handling, four output tabs, copy, and JSON export.
- Added sign-in-aware saving and a private searchable library with loading, error, empty, detail, and delete-confirmation states.
- Added responsive header/menu, footer, login, not-found, lab, and library styling.
- Added touch-sized controls, safe-area handling, reduced motion, and mobile workbench reflow.

### Platform and quality
- Added installable PWA support with static-asset precaching, network-first HTML navigations, and API/OAuth navigation exclusion.
- Added local Space Grotesk and IBM Plex Mono fonts and complete page metadata.
- Renamed the package to `morphlex` and removed obsolete PHP/Jasterish artifacts.
- Upgraded compatible dependencies, including the Hono Node runtime; no critical or high advisories remain.
- Verified production build, HTTP/API behavior, real persistence, authenticated browser flows, and desktop/phone layouts.
- Completed a 16-combination clean-session responsive pass with zero overflow, touch-target, console, request, or 404 failures; verified activated service-worker control and direct API navigation bypass.
- Added the standard ICO favicon fallback and raised the standalone login control to the 44px minimum target.

### Removed
- Removed Chevrotain/Jasterish grammar, AST/IR views, Three.js token scene, PHP parser/API, and Bluehost/cPanel deployment path. Those belonged to an earlier prototype and no longer describe this application.
