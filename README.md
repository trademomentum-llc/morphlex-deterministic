# Morphlex

**Speak like a human. Hand off like a spec.**

Morphlex is a full-stack spoken-language lexer concept for vibe coders and human–agent collaboration. It turns conversational requests into inspectable tokens, explicit constraints, clarification questions, an intent frame, and a reviewable agent brief. The demonstrator uses deterministic rules—not an LLM—and does not execute the requested task.

## Run

```bash
npm install
npm run dev
```

The development server runs at `http://localhost:3000`. The platform supplies the required `.env` values; do not commit or replace generated credentials.

## Verify and build

```bash
npm run lint
npx tsc -b --force
npm test
RUN_DB_INTEGRATION=1 npm test
npm run build
npm start
```

`npm run build` creates the frontend in `dist/public`, the PWA assets, and the production server at `dist/boot.js`. `npm start` serves the complete application.

## Interactive presentation

The home page lazy-loads a procedural Three.js language prism with four analysis-stage formations, drag rotation, named rotation/reset controls, and pause/resume. Reduced-motion starts paused, and browsers without WebGL receive a static prism. The lab's 3D token topology is driven by the real server response: category filters and selectable tokens expose exact source locations, with an exact-list alternative. `src/glass.css` supplies the frosted material system and responsive depth treatments.

## Vercel deployment

The repository includes `vercel.json`, a supported Hono entry at root `index.ts`, and one function bridge at `api/index.ts`. Shared backend code lives in `server/`; the rewrite sends nested `/api/*` requests to the single function while preserving their paths. The original Node/Kimi startup path remains available through `server/boot.ts` and `dist/boot.js`.

Push the repository and redeploy. No manual backend files need to be moved, and no Vercel build-settings override is required. Set the environment variables in Vercel Project Settings before using login or saved-library persistence:

- `APP_ID`, `APP_SECRET`, and `DATABASE_URL`
- `KIMI_AUTH_URL`, `KIMI_OPEN_URL`, and `OWNER_UNION_ID`
- `VITE_APP_ID` and `VITE_KIMI_AUTH_URL`

The OAuth provider must allow `https://YOUR_DEPLOYMENT_DOMAIN/api/oauth/callback`. Platform-issued Kimi credentials and database bindings are not portable secrets to copy into GitHub; configure authorized values for your own deployment. Public analysis uses the same serverless Hono application, while library and authentication behavior still requires valid environment configuration.

Local Vercel verification is available with `npx vercel dev --local`.

## GitHub and self-hosting

The GitHub source archive contains application source, lockfiles, configuration, and project documentation. Real `.env` credentials, dependency/build folders, and credential-bearing Git history are excluded; `ENVIRONMENT.example` contains blank placeholders only and is also ignored by Git.

```bash
npm ci
cp ENVIRONMENT.example .env
# Fill .env with values for your own runtime.
npm run build
npm start
```

Kimi OAuth and the platform database binding are Kimi-runtime capabilities and do not travel with exported source code. Running outside Kimi requires your own authentication integration and a compatible MySQL/TiDB database. Keep credentials server-side and review `TECHNICAL.md` before deployment.

To publish the extracted source as a new repository:

```bash
git init
git add .
git commit -m "Initial Morphlex release"
git branch -M main
git remote add origin https://github.com/YOUR_USERNAME/YOUR_REPOSITORY.git
git push -u origin main
```

## Routes

- `/` — concept, pipeline, comparison, and human–agent bridge.
- `/lab` — typed/spoken request analysis, four output views, copy/export, and optional save.
- `/library` — private saved analyses with search, detail, copy, and deletion.
- `/login` — Kimi OAuth entry.

## Privacy

Public analysis is available without an account. Anonymous telemetry stores only status, character/token/clause counts, duration, and timestamp. Transcript text, lexemes, and IP addresses are excluded. Transcripts and derived analyses are persisted only when an authenticated user explicitly saves them.

Speech recognition uses the browser's Web Speech API when available. Typed input follows the same server analysis path and is always available as a fallback.

## Project record

- `AGENTS.md` — engineering and verification rules.
- `REQUIREMENTS.md` — product contract and acceptance evidence.
- `DESIGN.md` — visual and interaction system.
- `TECHNICAL.md` — architecture, data model, operations, and verification log.
- `CHANGELOG.md` — release changes.
- `TODO.md` — completed work, remaining checks, and future candidates.
