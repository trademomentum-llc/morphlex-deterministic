# Morphlex Design

## Direction
A dark technical editorial system: part language laboratory, part product manifesto. The site explains the concept before inviting the visitor into a working lab. Oversized typography, hairline grids, exact technical labels, and high-contrast analysis surfaces make spoken structure feel tangible without decorative stock imagery.

## Visual primitives
- **Surfaces:** deep green-black OKLCH ink tones, raised dark panels, and warm paper output panels.
- **Accents:** signal lime for primary action and active states; aqua for secondary emphasis, focus, and interpretive structure; amber for warnings.
- **Typography:** Space Grotesk Variable for display/body and IBM Plex Mono for navigation, labels, source locations, and metadata.
- **Geometry:** rectangular controls, divided panes, tabular lists, restrained radii, and no nested decorative card stacks.
- **Brand asset:** the supplied luminous M appears in the header, footer, favicon, and application icons.

## Narrative structure
1. An oversized interactive MORPHLEX wordmark establishes the tactile relationship between speech and structure.
2. The hero pairs “Speak like a human. Hand off like a spec.” with a four-stage interactive semantic pipeline.
3. The concept section contrasts conventional text lexing with spoken collaboration.
4. A four-pass pipeline explains transcript, token stream, diagnostics, and intent frame.
5. A two-sided bridge shows the same checkout request as human speech and agent-readable structure.
6. Three principles—preserve, separate, clarify—bound the product claims.
7. The lab invitation leads into the real server-backed demonstrator.

## Product UI
- The lab places human input and shared structure side by side on large screens and stacks them on smaller screens.
- Light output surfaces distinguish derived structure from the dark source editor.
- Token offsets remain visible in a compact table; frame, handoff, and diagnostic views use explicit labels rather than decorative visualization.
- The library uses dense saved-request rows that expand into readable source and structure details.
- Authentication is deliberately absent from the public analysis path and appears only around persistence.

## Motion and interaction
- Short color, transform, and opacity transitions clarify state changes.
- A contained language marquee and waveform provide semantic texture.
- The interactive wordmark changes weight through pointer/touch position; no feature depends on it.
- Reduced-motion users receive static equivalents.

## Responsive behavior
- Desktop uses asymmetric twelve-column editorial layouts and a two-pane workbench.
- Below 760px the navigation becomes an explicit menu, grids become single-column, workbench actions wrap, and saved rows reflow.
- Example tabs and token content may scroll inside their own containers; the page itself must not overflow.
- Sticky header padding includes the top safe-area inset, footer padding includes the bottom inset, and interactive controls remain touch-sized.
