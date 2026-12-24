# Morphlex lexer verification and next-TODO gap analysis

Date: 2026-12-15

Candidate: `b98959cd0f9e5f20394ab63815a207e34ece886f` on `fix/signed-lexer-publication`.
Scope: current compiler stages, lexer execution, behavioral gaps, test coverage, and the next implementation milestones. This was an analysis and verification task; application source and TODO.md were not changed.

## Result

The lexer is active in the native executable, and all four supported ARM64 stages build and execute. The existing verification suite passes. Additional probes reproduced four correctness/error-handling defects that its current cases do not cover. The implementation currently ends at typed AST output, not an executable JStar program.

There are two distinct execution paths:

```text
Morphlex: stdin -> _lex -> morphology -> phrase AST -> semantics -> vector dump

JStar:    stdin -> raw tokenizer -> token map -> parser -> typed AST dump
```

The parser and type checker do not consume the Morphlex vector dump. The fuller NLP-to-JStar bridge in PIPELINE.md is a separate integration milestone.

## Verification evidence

| Check | Result |
| --- | --- |
| Fresh `make verify` | PASS: 35 cases, 532 native/reference comparisons, no failures/errors/skips |
| Pinned upstream Rust unit tests | 55 passed, none failed or ignored |
| Native builds | All four newly built executables are Mach-O arm64 |
| Linux x86-64 assembly | Assembly check passed; Linux execution was not performed |
| Additional runtime probes | 24 observations: normal smoke checks and targeted boundary/error probes |
| Freshness | HEAD unchanged, clean Git status, all 56 tracked file hashes unchanged |
| Independent review | Behavior/Spec/Bugs/Security and Standards/Quality/roadmap reviews completed; saved runtime findings independently checked |

The 35 suite cases consist of 17 native/reference cases and 18 verification-harness/legacy-runner cases. Passing fixture tests for the AetherOS runner do not establish a working external kernel or emulator.

Source wiring: [native lexer call](../morphlex_arm64.s#L2290), [raw-mode parser contract](../jstar_parse_arm64.s#L5), [parse/check/dump entry](../jstar_typed_arm64.s#L3677), and [reference dispatch](../test/reference/oracle.rs#L336).

Fresh smoke examples:

- Morphlex processed `the happy dog runs quickly in the park` into eight vectors, exactly matching the independent reference.
- Raw JStar tokenized `return 42` into two tokens, exactly matching the reference.
- Parser output was `program`, `S RET`, and `O IMM 42`.
- Typed output was `tprogram`, `T RET ty=01`, and `O IMM 42 ty=01`.

This establishes execution when the CLI programs are invoked. It does not claim that a persistent lexer service is running.

## Confirmed defects to fix first

All four findings are medium-severity correctness or reliability defects in the current prototype. They are priority-one work before extending the compiler backend.

### GAP-01: Token capacity silently drops valid input

- Location: `morphlex_arm64.s:1037-1040`, normal completion at `:1133`.
- Trigger: a regular stdin file containing 32,769 repetitions of `cat `, only 131,076 bytes, below the 256 KiB input buffer.
- Observed: 32,768 vectors, exit 0, no diagnostic. With 40,000 repetitions, only 32,768 vectors are produced. The 32,768-word boundary matches the reference.
- Cause: whitespace also consumes lexer token slots. Reaching 65,536 tokens branches to the same path as reaching end of input.
- Next TODO: distinguish capacity exhaustion from EOF. Either process the whole supported input or return an explicit nonzero capacity error without presenting a partial result as success.
- Acceptance: regression cases below, at, and above token capacity, all below the byte limit; separate cases around the byte limit. Preserve small-input reference parity.

### GAP-02: Contraction plus hyphen disagrees with the pinned lexer

- Location: `morphlex_arm64.s:958-970`; reference `morphlex-src/lexer.rs:65-89`.
- Trigger: `don't-run`.
- Observed: native output contains two vectors; the independent reference contains one compound vector. Both programs exit 0.
- Cause: native apostrophe handling returns before checking for a following hyphen. The Rust lexer checks both in sequence.
- Next TODO: preserve the reference transition from apostrophe handling into hyphen handling.
- Acceptance: differential cases for combined contraction/hyphen forms, trailing apostrophes/hyphens, and the already-supported standalone forms.

### GAP-03: A long contraction suffix loses morphology flags

- Location: `morphlex_arm64.s:1456-1457`, consumed at `:2161-2169`.
- Trigger: `cat'` followed by 255 ASCII letters.
- Observed: native morphology flags are `0x30`; the reference returns `0x12`. Adjacent clitic lengths 254 and 256 match.
- Cause: the suffix length, including the apostrophe, is 256 and is truncated to zero by a byte store. Later code interprets zero as no suffix and sets ROOT_ONLY.
- Next TODO: widen the representation or store suffix presence independently of the byte-sized length.
- Acceptance: cases around 255/256 and later multiples of 256, with exact flag comparison against the reference.

### GAP-04: Failed input/output reports success

- Read locations: `morphlex_arm64.s:2266`, `jstar_raw_arm64.s:768`, `jstar_parse_arm64.s:1128`, `jstar_typed_arm64.s:3756`.
- Write examples: `jstar_parse_arm64.s:2707`, `jstar_typed_arm64.s:3737`; Morphlex/raw output helpers also ignore write results.
- Trigger: invoke each newly built program with stdin closed, or with stdout closed.
- Observed: all four stages exit 0 without diagnostics in both conditions. On closed stdin, parser and typed output even contain a declaration with a nine-NUL name.
- Cause: syscall error results are not checked before treating the return value as a byte count. Failed output is followed by a success exit.
- Next TODO: handle the platform syscall error convention, preserve errors across helper calls, and provide reliable read/write completion and failure exits.
- Acceptance: closed-descriptor regressions, interrupted/partial-transfer coverage, and proof that the harness rejects failed I/O. Only closed-descriptor failures were reproduced in this analysis; interrupted and partial transfers remain untested.

## Supported limits and decisions before broader language support

| Gap | Current evidence | Next acceptance criterion |
| --- | --- | --- |
| Streaming stdin | All four delayed-pipe probes consume only the first chunk and exit 0. This is consistent with the documented one-read implementation in `test/reference/README.md:36`, not a newly introduced streaming regression. | Choose read-through-EOF within explicit limits, or expose and enforce a restricted input contract. Chunk boundaries must not silently change a complete accepted program. |
| Resource boundaries | Current nested test reaches depth 24 (`test/test_native.py:187`). Parser recursion, arenas, symbol storage, and output buffers need boundary-specific coverage. | Establish limits and test just below/at/above each; fail predictably without crashes, hangs, or misleading successful partial output. Deep stack limits were not measured. |
| Type validation | Current checker intentionally mirrors an infallible upstream annotator (`jstar_typed_arm64.s:50`). Arithmetic defaults to the first operand type (`:3041`); symbols persist across blocks/functions (`:3163`, `:3192`). | Define declarations, scope isolation, numeric promotion, assignment compatibility, and strict diagnostics before relying on the typed output for production code generation. These are inherited semantics, not parity regressions. |
| Quoted keyword behavior | Raw-mode contracts explicitly resolve a quoted keyword such as `"end"` through the keyword table (`jstar_parse_arm64.s:42`). | Decide whether this remains language behavior or literals must retain literal identity; add language-level acceptance tests before changing it. |
| Unicode and source locations | Unicode parity is expressly excluded from current verification. The historical JSON token/line-column contract in compiler_requirements.md is not the native hex-dump interface. | Adopt an explicit supported character set and diagnostic/span contract before claiming the older natural-English interface is implemented. |
| Output cost | Morphlex emits 45 one-byte writes per vector; raw JStar emits 63 per token. This follows from the source; throughput impact was not benchmarked. | Batch output, handle partial writes, and measure representative and token-dense workloads against a stated budget. |
| Hash compatibility | FNV-1a substitution is accepted and documented in Tech-Spec.md and reference provenance. | Coordinate any BLAKE3 migration across vectors, keyword/symbol tables, oracle, and serialized compatibility tests. This is not a current acceptance failure. |

## Ordered next TODOs

1. **Repair GAP-01 through GAP-04 and add permanent regressions.** Preserve the now-reproduced inputs. Re-run the full suite plus the added boundary/error cases after fixes. Do not treat the current green suite as evidence these gaps are closed.
2. **Reconcile TODO.md with current scope.** Mark raw ARM64 verification, raw parser, and raw type checker as implemented and freshly verified. Replace the combined unchecked parser-to-linker item with separate stages. Mark historical hashes and emulation totals as historical. Avoid a blanket full-parity claim until the new mismatches are fixed.
3. **Define the integrated frontend contract.** The executable JStar path is raw-tokenizer based. Either explicitly retain that mode or implement the full bridge in PIPELINE.md:331-340, preserving originals, lemmas, number/string ordering, and modifier categories. This needs an accepted requirements/design amendment before implementation expands beyond the present scope.
4. **Add a reproducible developer build and ARM64 CI execution.** The Makefile currently provides test/verify/catalog; verification deletes its temporary executables. Add documented build/run targets with ignored artifacts and a CI job that runs the actual native verification and retains evidence tied to the commit/toolchain. No tracked GitHub workflow currently runs these native checks.
5. **Port typed-AST to IR as the next compiler stage.** Pin the missing reference sources and define the interface, basic blocks, virtual registers, and invariants. Start with return, declarations, and arithmetic, then branches, nested loops, functions, strings, and globals. The code currently stops at a typed dump; missing IR/optimizer/codegen/linker calls occur only in the incomplete Rust excerpt at morphlex-src/jstar-mod.rs:441-448.
6. **Implement and execute the backend in a minimal vertical slice.** Reconcile the ARM64 compiler host with the documented x86-64/ELF output target. Preserve that target unless the specification is amended. Prove `return 42` exits with 42 and `print "hello"` emits the expected output in the selected runtime before adding larger programs.
7. **Resume self-hosting only after its prerequisites exist here.** Cargo.toml, jstar/compiler.jstr, the backend modules, and bootstrap binaries are absent from this checkout. Recover/pin the intended source and environment, reproduce nested-loop and data-section behavior independently, then compare deterministic stage-2/stage-3 outputs. The two historical failure diagnoses in TODO.md are not reproduced by current local tests.
8. **Separate external integration work from compiler milestones.** AetherOS, neuro screening/ethical support, LLM, sensor, audio, and daemon TODOs depend on other projects. Assign explicit owners, entrypoints, dependencies, and independent verification instead of treating their source files as active integration. Observability for this checkout should report real bounded verification results and freshness; the current Git fallback alone does not demonstrate compiler health collection.

Recommended first implementation slice: the four confirmed frontend defects and their regression tests, followed by the roadmap correction. Backend implementation should follow an explicit frontend/target contract.

## Coverage and artifacts

Authority consulted: Requirements.md, Design-Spec.md, Tech-Spec.md, PIPELINE.md, compiler_requirements.md, TODO.md, README.md, the native verification harness and reference provenance, and the Sovereign/Structure governance files.

The independent reviews covered runtime behavior and source boundaries, test omissions, roadmap consistency, build/CI, and ownership of ancillary integration material. They did not execute extra tests; the coordinator ran the fresh suite and all runtime probes once.

No source remediation, commit, push, PR modification, or merge was performed. The review concerns the checked-out feature branch; it does not establish that these stages have been merged into main or deployed as a service.

Evidence directory: `/private/tmp/morphlex-gap-analysis-20261215-yf1l0051/`

- `baseline.json`, `freshness.json`: candidate identity and all tracked-file hashes.
- `make-verify.log`, `native.json`: full-suite result and test fingerprints.
- `binary-identities.txt`, `bin/`: newly built ARM64 executables and pinned reference executables used for probes.
- `runtime_probes.py`, `runtime-probes.json`: reproducible probes, exit codes, output hashes, short outputs, and reference comparisons.

The existing suite remains green, while the added probes expose real gaps. Both results refer to the same unchanged candidate.
