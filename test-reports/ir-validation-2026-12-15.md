# Morphlex first IR slice and validation

Date: 2026-12-15
Base revision: `b98959cd0f9e5f20394ab63815a207e34ece886f`
Branch: `fix/signed-lexer-publication`
Candidate: local uncommitted changes recorded in the evidence directory below.

## Implemented next step

The fifth native executable, `jstar_ir_arm64`, reuses the verified raw tokenizer,
parser, type checker, and checked I/O. Its first slice lowers immediate values,
implicit results, add/subtract/multiply/divide, negation, returns, and parser no-ops
into one `_start` function and one `entry` block. It materializes IR before output.

Unsupported statements or operands and instruction-capacity exhaustion fail with
exit 2 and no stdout. The capacity is 4,096 instructions, including no-ops. Existing
single-read limits and frontend recovery/type-annotation behavior are preserved.
Declarations, variables, data, control flow, functions, and code generation remain
separate later slices. This stage does not execute arithmetic or emit machine code.

Run it from the repository root:

```sh
make ir
printf 'add 1 2 return it\n' | .build/jstar_ir_arm64
```

The observed result contains `bin dest=0 op=00 ty=01 lhs=i:1 rhs=i:2` followed by
`return r:0`. The README documents usage; TODO.md separates current status from
historical port notes. Requirements/Design/Tech AMEND-001 define the current slice.
All three original specification bodies remain exact byte prefixes.

## Test results

| Check | Result |
| --- | --- |
| Final `make verify` | PASS: 50 cases, 631 native/reference comparisons, zero failures/errors/skips |
| Upstream Rust unit tests | PASS: 65, comprising the original 55 frontend tests and 10 IR tests |
| Native builds | PASS: all five ARM64 executables built from current source |
| Earlier Linux x86-64 source | Assembly check passed; Linux execution was not performed |
| `make ir` and documented CLI smoke | PASS; exact hand-written IR golden |
| New stable IR cases | MLX-IR-001 through MLX-IR-006, mapped to MLX-R7 through MLX-R9 |
| Prior defect regressions | All nine retained and passing; I/O cases now also exercise the IR executable |
| Capacity boundaries | Pure arithmetic, pure no-op, and mixed sequences checked below/at/above 4,096 |
| Mutation sensitivity | All four deliberate defects detected by assertion failures, with no setup errors |
| Source freshness | All 47 current fingerprints match final report and candidate snapshot |
| Source diff | `git diff --check` passed; changed files are ASCII |

The four isolated mutations erased an opcode, froze implicit-result selection,
silently truncated at capacity, and ignored an unsupported statement. The tests
caught each. Mutations were built in temporary directories; production source
was not changed for these probes.

## Findings validated and resolved

- Initial fixtures assumed `modulo`, `not`, and `nop` were raw-mode operation
  keywords. Inspection of the pinned token map and observed typed output disproved
  that assumption. This slice and its fixtures now use the existing grammar;
  unsupported forms have explicit rejection coverage.
- A pipe-backed over-capacity fixture could provide only the first chunk to the
  documented single-read interface. File-backed stdin now supplies the full input.
- Independent review identified a missing no-op/mixed-capacity test boundary.
  Permanent cases were added, and the entire suite was rerun on the final source.
- Both independent reviews completed with no remaining validated findings across
  Standards, Spec, Bugs, Quality, and Security. Reviewers inspected source and
  execution evidence; the coordinator owned test execution.

## Provenance

The IR source was fetched from the same revision as the existing frontend oracle:
[upstream ir.rs](https://github.com/trademomentum-llc/apps/blob/0107c79000d59095e45413e7a8161519552d4ed9/src/jstar/ir.rs).
Its Git blob is `3fec5c4b6431e812d7d47df6080114c071ff0571`. Archived local copies
had a different blob and were not used as the baseline. The adapted source differs
only in punctuation on 31 comment lines; both reviewers independently checked this.
Its SHA-256 is `91322940c908485238b1007bcae848e22c070c15481fadb8699da4492fa01875`.
Licensing and the existing reference provenance are preserved.

## Blocked or unverified checks

- The actual external AetherOS runner was attempted with `--category all`. It
  exited 1 before running kernel tests because
  `/Users/admin/Projects/Sovereign/jasterish-microkernel/Makefile` is absent.
  The local legacy-runner fixture tests passed; they do not constitute a kernel boot.
- The portfolio spec checker was located in the iCloud copy and run read-only
  against the live portfolio root and seal. It reports 78 passing and 68 failing
  records. Before/after output is byte-identical; failures predate this work and
  are outside Morphlex. The current Morphlex triad has no registry entries, so
  its append-only preservation was separately verified against saved pre-change
  bytes. This is not a passing portfolio specification gate. No seals were changed.
- No machine-code execution, full NLP/LLM integration, model training, external
  kernel integration, or remote publication is established by these results.

## Evidence

Directory: `/private/tmp/morphlex-ir-20261215-u4uh3mvd/`

- `before.json`: previous four-fix candidate and working-tree inventory.
- `candidate.json`, `native.json`, `cases.json`, `make-verify.log`: final exact-state
  evidence (50 cases / 631 comparisons). `first-full-pass/` retains the superseded
  50-case / 627-comparison pass before the added capacity boundaries.
- `ir-focused.log`, `ir-focused-corrected.log`: development results, including the
  failed fixture assumptions and their corrections.
- `make-ir.log`, `ir-smoke.txt`, `bin/`: public build/run proof and retained binaries.
- `mutation_probes.py`, `mutation-results.json`, `mutation-*.log`: reproducible fault
  injection and assertion-failure evidence.
- `upstream-ir-raw.b64`, `upstream-ir-provenance-check.json`: original bytes and
  independent blob/adaptation verification.
- `spec-prefix-checks.json`, `spec-check-before.log`, `spec-check-after.log`,
  `portfolio-spec-check.json`: local preservation and failed portfolio-gate evidence.
- `aetheros.log`: blocked external integration attempt.
- `reviews.md`, `final-state.json`: independent findings and final freshness.

Changes remain local and uncommitted. No commit, push, PR change, merge, or deployment
was performed. The next native IR slice is declarations and variable load/store.
