# Morphlex Agent Guide

## Product anchor
Morphlex is a natural **spoken-language lexer** for vibe coders and other people who think conversationally. It preserves what a person said, exposes actionable structure, and creates a reviewable handoff for an AI agent. It is not presented as universal language understanding, an LLM, or an autonomous task executor.

The deterministic source of truth is `contracts/morphlexParser.ts`, with shared contracts in `contracts/morphlex.ts`. Product claims must stay tied to that implementation and its tests.

## Runtime contract
- React 19 + TypeScript + Vite frontend.
- Hono + tRPC 11 + SuperJSON server.
- Drizzle ORM with MySQL/TiDB-compatible persistence.
- Kimi OAuth for optional accounts; public analysis does not require login.
- Browser Web Speech API for optional dictation, with typed input on the identical server path.
- Production starts with `npm start` and serves `dist/public` through `server/boot.ts`.
- Vercel detects root `index.ts`, which exports the same Hono application from `server/app.ts`; shared backend code stays in `server/`, never root `api/`.

## Engineering rules
- Preserve original lexemes and exact UTF-16 source offsets; never silently replace the transcript.
- Keep explicit actions and constraints separate from derived acceptance checks and clarification questions.
- Recompute analysis on the server before saving. Never trust a client-supplied structure.
- Scope every saved-analysis read and delete by the authenticated user ID.
- Public telemetry may contain only status, input length, token/clause counts, duration, and timestamp—never transcript text, lexemes, or IP addresses.
- Transcripts and analyses may be persisted only after an explicit authenticated save.
- Use Drizzle for application data access. Never drop tables or use destructive migration recovery.
- Do not modify generated `.env` credentials or hand-write a replacement OAuth flow.
- Preserve semantic HTML, keyboard operation, 44px touch targets, safe-area handling, reduced motion, and responsive layouts.
- Keep HTML navigations network-first; never precache an HTML fallback. The service worker must exclude `/api/` navigations so OAuth and API requests always reach the server.
- Distinguish preview versions from publication; only the user can publish.

## Project map
- `contracts/morphlex.ts`: token, clause, intent-frame, handoff, diagnostic, and example contracts.
- `contracts/morphlexParser.ts`: deterministic tokenizer, clause segmentation, intent extraction, and diagnostics.
- `contracts/morphlexParser.test.ts`: unit and regression coverage.
- `server/morphlexRouter.ts`: public analysis and authenticated save/list/delete procedures.
- `server/queries/savedAnalyses.ts`: ownership-scoped persistence operations.
- `server/queries/savedAnalyses.integration.test.ts`: opt-in real-database CRUD and isolation test.
- `db/schema.ts`: users, saved analyses, and anonymous run telemetry.
- `src/components/ParserWorkbench.tsx`: spoken/text lab and all analysis states.
- `src/pages/Home.tsx`: concept narrative and interactive pipeline.
- `src/pages/Library.tsx`: private searchable saved-analysis library.
- `src/index.css`: complete responsive editorial visual system.

## Verification duty
Run `npx tsc -b --force`, `npm test`, and `npm run build` after changes. Run `RUN_DB_INTEGRATION=1 npm test` when database behavior changes. Verify the production server and browser flows at desktop and ph