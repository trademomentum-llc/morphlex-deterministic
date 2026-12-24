# Morphlex TODO

## Completed
- [x] Explain spoken-language lexing and the human–agent communication bridge.
- [x] Implement deterministic spoken tokenization, clause segmentation, intent extraction, diagnostics, and agent handoff.
- [x] Add exact offsets and regressions for polite commands, sequential actions, smart apostrophes, and constraints.
- [x] Implement the Hono/tRPC analysis API and anonymous content-free telemetry.
- [x] Implement optional Kimi authentication and ownership-scoped saved analyses.
- [x] Verify real database create/read/isolation/delete behavior without destructive migrations.
- [x] Build the responsive concept site, spoken/text lab, and private searchable library.
- [x] Add speech fallback, copy, JSON export, loading/error/empty/stale states, and two-step deletion.
- [x] Add PWA support, local fonts, metadata, safe areas, touch targets, and reduced motion.
- [x] Verify production API and authenticated browser flows at desktop and phone sizes.
- [x] Remove critical/high dependency advisories without forced breaking toolchain changes.
- [x] Update all required project documents to match the current product.
- [x] Run the final clean-session production browser pass at 375, 430, 1024, and 1440px after the last rebuild.
- [x] Move shared backend code to `server/`, add the Vercel Hono entry, and verify Vercel's local browser/API runtime.
- [x] Add the interactive Three.js language prism, glass material system, data-driven token topology, compact layouts, and reduced-motion/static fallbacks.
- [x] Verify the 3D scene loop, all four routes at four viewport widths, and the Vercel nested-API rewrite in a real browser.

## Future candidates
- [ ] Expand spoken-rule coverage only behind a new grammar version with regression fixtures.
- [ ] Add a real-account OAuth smoke test in an environment with authorized test credentials.
- [ ] Run a production Vercel smoke test after configuring deployment environment variables and the OAuth callback domain.
- [ ] Revisit remaining moderate upstream development/build advisories when compatible fixes are available; do not apply breaking downgrades solely to silence audit output.
- [ ] Add user-visible saved-entry renaming if product research shows a need; preserve server ownership rules.
