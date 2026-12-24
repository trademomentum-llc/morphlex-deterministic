# Morphlex Design

## Direction
A tactile language laboratory: asymmetric editorial typography meets dimensional glass instrumentation. The interface makes spoken structure feel physical without hiding the underlying workflow. Deep off-black space, frosted translucent layers, warm paper output, and restrained lime signals carry the system from concept through analysis and saved work.

## Visual primitives
- **Surfaces:** off-black OKLCH ink, translucent white-at-7–12% glass, warm off-white output, and opaque fallbacks when backdrop blur is unavailable.
- **Accents:** pale lime for action and selection; mint for interpretive structure, focus, and dimensional depth; amber for warnings.
- **Typography:** Space Grotesk Variable for display/body and IBM Plex Mono for navigation, labels, provenance, and metadata.
- **Geometry:** 16–26px optical-glass radii, one-pixel translucent edges, inset top highlights, broad soft shadows, and divided workspaces rather than decorative card nesting.
- **Depth:** layered wordmark transforms, a real Three.js language prism, elliptical topology orbits, and small transform transitions tied to explicit controls.
- **Brand asset:** the supplied luminous M remains in the header, footer, favicon, and application icons.

## Narrative structure
1. The oversized interactive MORPHLEX wordmark establishes tactile language through weight, lift, and depth.
2. The hero pairs “Speak like a human. Hand off like a spec.” with a morphing four-stage language prism.
3. A static three-part principle rail replaces decorative motion with readable product boundaries.
4. The concept section contrasts conventional text lexing with spoken collaboration inside one divided glass panel.
5. A four-pass pipeline explains transcript, token stream, diagnostics, and intent frame.
6. A two-sided bridge presents the same checkout request as human speech and agent-readable structure.
7. Three principles—preserve, separate, clarify—bound the product claims before the working lab.

## Product UI
- The lab places human input and shared structure side by side on large screens and stacks them on smaller screens.
- Light output surfaces distinguish derived structure from the dark source editor.
- Token Stream offers both a 3D topology and an exact list. The topology uses actual server tokens, category filters, elliptical relationships, and selectable provenance; it is not a decorative mock dataset.
- Desktop topology shows at most 24 tokens; compact screens show at most 14 to preserve legibility.
- The library uses frosted saved-request rows that expand into readable source and structure details.
- Authentication remains absent from public analysis and appears only around persistence.

## Motion and interaction
- Short transform, color, and opacity transitions clarify state changes; primary controls have layered pressed states.
- The prism remaps one token family into waveform, helix, frame, and handoff formations through the four pipeline buttons.
- Drag rotates the prism; named left/right/reset buttons provide equivalent keyboard/touch paths. Pause/resume controls animation explicitly.
- Reduced-motion starts the scene paused. Unsupported WebGL displays a static CSS prism without console errors.
- All motion channels share one 18-second clock. Capture mode disables continuous rendering and exposes deterministic seeking.

## Responsive behavior
- Desktop uses asymmetric twelve-column editorial layouts and a two-pane workbench.
- Below 760px navigation becomes an explicit frosted menu, grids become single-column, workbench actions wrap, and saved rows reflow.
- Example tabs and topology filters may scroll inside their own containers; the page itself must not overflow.
- Sticky header padding includes the top safe-area inset, footer padding includes the bottom inset, and visible controls remain at least 44px.
