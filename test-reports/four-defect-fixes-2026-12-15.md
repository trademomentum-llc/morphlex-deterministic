# Morphlex four-defect repair evidence

Date: 2026-12-15

Base: `b98959cd0f9e5f20394ab63815a207e34ece886f`
Branch: `fix/signed-lexer-publication`
Candidate: the uncommitted source files identified in `candidate.json` below.
Scope: the four reproduced frontend defects and permanent regressions, before IR.
Requirements: existing MLX-R1 (fresh builds), MLX-R2 (native behavior and independent
reference comparisons), and MLX-R4 (repeatable verification and failure reporting).
The specification triad and reference algorithms/provenance were not changed.

## Implemented behavior

| Finding | Repair | Regression coverage |
| --- | --- | --- |
| GAP-01: token exhaustion silently succeeded | Morphlex exits 2 with a capacity diagnostic before emitting vectors if unread input remains after 65,536 tokens. Exact capacity succeeds. | MLX-MORPH-005: 65,534/65,535/65,536 tokens succeed against Rust; three over-capacity inputs fail with empty stdout. |
| GAP-02: contraction then hyphen diverged from Rust | Apostrophe handling continues into the hyphen check, with an input-end guard. | MLX-MORPH-003: 17 combined, trailing, repeated, uppercase, and ordinary forms; MLX-MORPH-006: five word-ending cases near/at the byte limit. |
| GAP-03: long clitic lost suffix flags | WordInfo stores suffix presence as a boolean instead of a truncated length. Entry size and other offsets are unchanged. | MLX-MORPH-004: 12 clitic lengths, including 255, 511, and 1023; exact Rust output and flags 0x12. |
| GAP-04: failed I/O reported success | All four executables use shared Darwin carry/errno checks. EINTR retries, writes complete partial transfers, and permanent or zero-progress errors exit 2 with best-effort stderr. | MLX-IO-001 through MLX-IO-005: closed descriptors in every executable, closed stderr, seven deterministic helper scenarios, and verifier rejection of failed I/O. |

`native_io.inc` is included by all four ARM64 programs and covered by verification
fingerprints. The raw tokenizer's leaf print helper uses a tail call so the caller's
return address is preserved. Existing resource-overflow exits in parser/type-checker
remain unchanged.

## Verification

- New public-interface regressions were first run against the retained, freshly
  built pre-fix binaries. Six cases produced 26 failing subtests and zero setup
  errors, detecting all four original defects and related boundary examples.
- `make verify` passes: 44 cases, 569 native/reference comparisons, 55 upstream Rust
  unit tests, zero failures/errors/skips. This adds nine stable regression cases.
- All four native executables were rebuilt. The older Linux x86-64 source assembled;
  no Linux runtime verification is claimed.
- Four deliberate helper defects in disposable copies were detected: removed read
  retry, removed write retry, missing write-pointer advance, and ignored zero progress.
  These produced assertion failures, not build/setup errors. Production files were
  not mutated for this check.
- Full-suite source fingerprints were unchanged during execution and matched all
  45 current source inputs afterward. `git diff --check` passes.
- Independent behavior and source reviews inspect the same uncommitted candidate;
  review results are retained with the evidence below.

The deterministic syscall stand-in verifies retry and completion logic while
using actual reads/writes for successful transfers. It does not establish real
OS signal-delivery behavior. Success scenarios assert the entire call sequence;
failure scenarios additionally assert output, diagnostic, and exit status.

## ML workflow applicability

The user invoked `agentic-council:ml-workflow` for the broader ML use case. The
repository's TODO.md explicitly includes MorphlexLLM, training-data requirements,
training-job reporting, and checkpointing. `morphlex-src/lib.rs` declares an LLM
module, while its shown compile path and the four executable stages are deterministic.

For this slice, the ML workflow's reproducibility and evaluation concerns map to
versioned source/toolchain evidence, independent expected outputs, stable regression
inputs, and rejection of truncated or failed preprocessing output. A downstream
consumer must check the compiler exit status before accepting its output.

The model prediction target, dataset/split policy, model-quality metric and threshold,
serving contract, and promotion/drift criteria still need an accepted ML-specific
definition before designing or evaluating that integration. The current compiler
suite is not evidence of model quality. No model training, deployment, or IR extension
was performed for these repairs.

## Remaining limits and delivery state

The existing single-successful-read, 262,144-byte stdin contract remains. Streaming
through EOF, Unicode parity, broader arena/recursion limits, language/type-system
redesign, and IR/backend work are outside this repair. Output already transferred
before a later write failure cannot be withdrawn; callers must reject the nonzero exit.

Changes are local and uncommitted. No push, pull-request edit, merge, or deployment
was performed. Publication still requires its separate current-candidate gates.

Evidence directory: `/private/tmp/morphlex-four-fixes-20261215-87imzldm/`

- `regressions-before.json`, `regressions-before.log`: original-defect detection.
- `regressions-after.log`, `io-probes.log`: focused development checks.
- `make-verify.log`, `native.json`, `cases.json`: full-suite results and case catalog.
- `candidate.json`, `tracked.diff`, `native_io.inc`, `io_probe.s`: exact checked source.
- `mutation-checks.json`, `mutation-*.log`: executable sensitivity evidence.
- `toolchain.json`: host, Python, Rust, Clang, and SDK versions.
- `reviews.md`, `final-state.json`: independent review and final freshness evidence.

The original audit remains in `test-reports/lexer-gap-analysis-2026-12-15.md` and
`/private/tmp/morphlex-gap-analysis-20261215-yf1l0051/`.
