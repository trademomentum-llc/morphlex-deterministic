# Local variables and memory validation - 2026-12-15

Implemented scope: Requirements.md MLX-R25 through MLX-R28 / AMEND-005.
The assembly compiler now resolves local variables and fixed buffers, emits
width-specific loads/stores, captures scalar values, computes native addresses,
and checks indexed/indirect accesses on ARM64 and x86-64. The CLI supports the
same source on both existing executable targets. No C translation, runtime
interpreter, dependency installation, global configuration, commit, or push was
introduced by this slice.

Candidate: branch `fix/signed-lexer-publication`, HEAD
`b98959cd0f9e5f20394ab63815a207e34ece886f`, including the existing dirty tree.
The candidate manifest records 90 paths. This slice changes 19 prior files and
adds six; 65 other pre-stage fingerprints remain unchanged. All three pre-stage
specification files are exact byte prefixes of the amended files. Every changed
source is ASCII; `git diff --check` passes. Existing staged/untracked work was
preserved. The portfolio-wide specification checker is unavailable at the
mandated path; these are local prefix checks, not a portfolio attestation.

## Verification

Command: `python3 test/verify.py` (the `make verify` entrypoint).

- 93 cases: 0 failures, 0 errors, 0 skips.
- 631 frontend/reference comparisons and 65 pinned upstream Rust tests.
- 150 earlier codegen assembler comparisons and 150 executions.
- 36 packaging comparisons/executions; 17 SHA-256 vectors.
- 18 earlier CLI comparisons/executions.
- 103 new memory IR comparisons against independent lowering.
- 206 memory assembler comparisons and 206 executions.
- 6 memory CLI/container executions.
- All 82 previous case catalog rows retained exactly; 11 memory cases added.
- All 90 source fingerprints unchanged through the final suite and mutation runs.

The memory oracle consumes the pinned Rust typed AST, not native compiler output
or the old upstream memory IR. A bytearray model defines semantics independently
of the symbolic assembly oracle. Native ARM64 and isolated QEMU execution compare
full 64-bit results and ABI preservation. Stack poisoning makes zeroing observable.
The public example builds for both targets, exits 42 on the Mac, and passes
`codesign --verify --strict`. Final `.build` tools were rebuilt from the candidate.

| Criterion | Evidence |
| --- | --- |
| MLX-R25 layouts, symbols and bounds | MLX-MEM-001, 007, 008; capacity mutations |
| MLX-R26 widths and value capture | MLX-MEM-002, 003, 004; sign/store/scalar mutations |
| MLX-R27 checked pointers | MLX-MEM-005, 006, 011; original runtime failures and bounds mutation |
| MLX-R28 deterministic integration | MLX-MEM-009, 010; full suite and all eight mutation probes |

## Defect detection and review corrections

Six deliberate encoder/lowering defects each produced one assertion failure and
zero test errors: signed byte load, store width, zeroing register, named bounds
bypass, indirect end-bound bypass, and scalar-value lowering. Independent runtime
observations showed wrong values or successful return instead of the required
trap. Two more mutations relaxed the storage/object capacities: exact-source
negative tests caught incorrect acceptance of 65,537 bytes and 257 locals.

Independent review found an overly restrictive indirect-index precheck and a
rejection-test prefix that masked intended capacity guards. Both original
indirect triggers were reproduced as runtime traps on both targets before
correction. The backends now check nonnegative indices, scaling and addition
overflow, and the complete effective access range. Widths larger than the arena
trap unconditionally. MLX-MEM-011 verifies recovered effective addresses for loads
and stores at every width, plus positive scale overflow.

Negative tests now validate and compile the exact source. This exposed two test
inputs using non-keywords `self`/`by`; they were corrected to the existing raw
keywords `this`/`with`. The independent model also must reject every negative
source before the compiler checks run. The frontend was not changed.

Development-only setup failures (an unencodable poison constant and an initial
capacity-mutation constant) were corrected and are excluded from successful
defect-detection evidence. The earlier candidate/report is retained separately.

## Limits

Locals only: at most 256 objects, 64 KiB logical storage and 4,096 IR records.
Globals, heap allocation, functions/control flow, pointer escape analysis, and
arbitrary host-memory access remain future work. Indirect bounds cover the whole
local arena, including alignment padding; they do not establish object provenance
or general memory safety. Native pointer values are process-specific and expire
when the function returns. The existing recovering raw parser is preserved.
ELF execution uses QEMU 11.1.4's ELF loader plus the documented exit-ABI adapter;
this is not a full Linux-kernel or bare-metal system validation.

Evidence directory: `/private/tmp/morphlex-memory-20261215-uhe2yj_s`. It retains baseline/candidate/final manifests,
full reports, original reproductions, test binaries, mutation sources/results,
CLI smoke evidence, and review records. Both independent reviews pass with no remaining actionable findings; see reviews.md in the evidence directory.
