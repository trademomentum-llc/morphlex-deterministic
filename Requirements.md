# Morphlex deterministic compiler requirements

This document records the existing compiler contracts and the publication repair
requested on 2026-12-14. `compiler_requirements.md` retains the earlier compiler
task descriptions; `PIPELINE.md` describes the complete target pipeline.

## Current scope

The runnable implementation in this checkout consists of four macOS ARM64
assembly programs: the Morphlex vectorizer, raw JStar tokenizer, parser, and type
checker. The x86-64 assembly is an earlier Linux variant. `morphlex-src/` contains
Rust reference excerpts, not a complete Cargo package. The kernel tests and
telemetry generator scripts are integration material for the separate AetherOS
project; this checkout contains neither its kernel nor its emulator launcher.

## Acceptance criteria

- MLX-R1: Build all four ARM64 programs from tracked assembly, independently of
  prebuilt executables. Fail verification on a compiler or linker error.
- MLX-R2: Verify tokenizer, parser, type-checker, and morphology behavior through
  their stdin/stdout interfaces against independent reference logic and explicit
  documented examples. Include numeric boundaries, quoted text, comments,
  malformed constructs, nesting, and deterministic stress inputs.
- MLX-R3: Pin reference-source provenance and document the existing FNV-1a
  substitution for upstream BLAKE3. Tests must not manufacture expected results
  from the assembly programs under test.
- MLX-R4: Provide one repeatable local verification command. It must validate
  Python syntax, test-case identities, assembly builds, behavioral comparisons,
  and the test runner's failure reporting. Missing tools, zero tests, crashes,
  mismatches, and timeouts must fail rather than report success.
- MLX-R5: Repair the legacy AetherOS runner's syntax and failure handling while
  retaining its explicit external dependencies. A simulated kernel build or
  absent emulator must never count as a passing kernel test.
- MLX-R6: Keep generated executables, object files, Finder metadata, and reports
  out of the source commit. Preserve the original unsigned commit locally and
  publish a new signed commit through a pull request after all applicable local
  checks, fresh security scans, and required repository guards pass.

## Limits

This slice does not implement IR, optimization, machine-code generation, linking
of JStar programs, or the AetherOS kernel. Verification claims must distinguish
the supported ARM64 compiler stages from those future and external components.
