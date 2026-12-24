# Morphlex Requirements

## Problem
People speak in corrections, preferences, filler, context, and boundaries; agents work best with explicit goals, tasks, constraints, and acceptance criteria. Vibe coders should not need to translate every thought into a rigid prompt template before an agent can help. Morphlex makes that translation visible and reviewable instead of hiding it behind an opaque model call.

## Audience
- Vibe coders who communicate intent conversationally.
- People directing AI agents through multi-step or ambiguous tasks.
- Agent builders who need an inspectable human–agent interface layer.

## Functional requirements
- [x] Explain spoken-language lexing and the human–agent communication bridge.
- [x] Accept typed requests and optional browser speech recognition.
- [x] Analyze all input through a real same-origin server API.
- [x] Preserve the source transcript and exact token offsets/locations.
- [x] Classify pragmatic tokens: action, deliverable, constraint, context, qualifier, filler, term, and punctuation.
- [x] Segment sequential actions, polite question-form commands, and explicit boundaries.
- [x] Produce an intent frame containing goals, actions, deliverables, preferences, technologies, constraints, and open questions.
- [x] Produce a reviewable agent handoff with objective, tasks, constraints, acceptance checks, questions, and source transcript.
- [x] Diagnose missing actions, vague references, and context requiring confirmation.
- [x] Support examples, clear/reset, Cmd/Ctrl+Enter, loading, error, empty, stale, and actionable states.
- [x] Support four result views, copy, and JSON export.
- [x] Require authentication only for persistence, not for public analysis.
- [x] Save, list, search, expand, copy, and permanently delete private analyses.
- [x] Recompute saved analyses on the server and enforce ownership on reads/deletes.
- [x] Provide an interactive 3D language prism with analysis-stage formations, drag/named rotation controls, pause/resume, and static/reduced-motion fallbacks.
- [x] Provide a real-data 3D token topology with category filters, selectable provenance, compact-screen limits, and an exact-list alternative.
- [x] Provide installable PWA metadata, static-asset precaching, and network-first HTML navigations without intercepting API/OAuth routes.

## Privacy and safety requirements
- [x] Public analysis stores only anonymous counts and timing when telemetry is available.
- [x] Telemetry excludes source text, lexemes, and IP addresses.
- [x] Transcript and derived structure persist only after explicit authenticated save.
- [x] The interface states that extraction uses deterministic rules, not an LLM.
- [x] The interface states that it does not execute the requested task.
- [x] Ambiguity becomes a visible question rather than a hidden assumption.

## Responsive and accessibility requirements
- [x] Responsive editorial site, lab, authentication, and library layouts.
- [x] Mobile navigation and no page-level horizontal overflow at tested phone sizes.
- [x] Minimum 44px primary touch targets and safe-area-aware sticky header/footer.
- [x] No hover-only feature; the wordmark responds to pointer and touch input.
- [x] Keyboard focus styles and reduced-motion behavior.

## Non-goals
- General English comprehension or hidden semantic inference.
- Server-side audio transcription.
- Executing code, bookings, deployments, or other requested tasks.
- Replacing human review of the generated handoff.
- Presenting the uploaded compiler/MMU materials as a working Morphlex implementation.

## Acceptance evidence
- Seven deterministic parser regressions and three serverless Hono request regressions pass.
- A real database integration test passes create, owner read, cross-user isolation, rejected cross-user delete, owner delete, and cleanup.
- Production API checks pass valid analysis, telemetry recording, empty-input rejection, and unauthenticated private-route rejection.
- Browser checks cover analysis, tabs, empty input, copy, export, speech-error fallback, save, search, expansion, deletion, and reload persistence.
- The 3D scene renders and its loop endpoints are pixel-identical; stage controls, pause, rotation, and drag are verified. Sixteen clean-session route/viewport checks pass with no horizontal overflow, undersized visible controls, console errors, failed requests, or 404s.
