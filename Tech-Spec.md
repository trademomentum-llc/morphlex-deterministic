# Morphlex verification technical specification

Authority: `Requirements.md`; design: `Design-Spec.md`.

## Toolchain and interfaces

- Runtime target: macOS on ARM64, Apple assembler/linker and macOS SDK.
- Harness: Python 3 standard library and Rust compiler; no package download is
  required during verification.
- Runtime programs read text from stdin and produce deterministic text dumps.
- Reference baseline: `trademomentum-llc/apps` commit
  `0107c79000d59095e45413e7a8161519552d4ed9`, the revision named in the type-checker
  port. Preserve licensing and record checksums and adapter transformations.
- Raw tokenizer dump: seven hexadecimal fields per token. Morphlex dump: five
  hexadecimal fields. Parser/type-checker dumps use the grammars in their source
  headers.
- Reference hashing uses FNV-1a 32-bit to match the port's documented convention;
  it does not claim BLAKE3 compatibility.

## Required checks

`make verify` is the public local check; `make test` runs the same required checks
so the portfolio verification guard discovers and executes them. Verify Python
syntax, build all native stages, compile the reference, validate test identities,
exercise documented outputs and independent comparisons, and test failure paths.
Keep test reports and build output ignored. Fail on unsupported host or missing
tools instead of skipping required native execution.

Fresh Semgrep and Gitleaks scans are additional publication requirements. Their
reports must state coverage limits for assembly and the reference excerpts.
GitHub's configured CodeQL analysis and PR review requirements remain in force.

## Recovery and provenance

Original local commit: `a52f0c3313c866ce306e154a63ebfe5ddb63bf16`.
Remote signed baseline: `0818112d2fb48d4b89c402481d85dd9ec9b55918`.
Create new commits rather than amending or deleting those records. Verify the
new commit signature before push and read back its remote verification status.
