# Native machine-code validation - 2026-12-15

The first direct ARM64 and x86-64 machine-code slice passes verification and
independent review. The user-selected mission is recorded in AMEND-002: pure
assembly bootstrap, compiler written in Jasterish, verified self-hosting, and
systems-language capability on both targets. Those broader capabilities remain
future milestones; this slice produces raw callable function bodies.

## Implemented behavior

- Both compiler executables run on ARM64 macOS and reuse the existing typed
  frontend and materialized IR. The old frontend and textual IR interfaces remain.
- Generated functions support add, subtract, multiply, divide, negate, immediate
  values, implicit result registers, no-ops, and returns. They return full-width
  64-bit values and preserve the specified calling convention.
- Wrapping arithmetic, signed division, invalid-division traps, return selection,
  4,096-instruction capacity, error output, and deferred binary output match
  Requirements.md MLX-R13 through MLX-R15.
- `make codegen` builds the two emitters. Neither invokes a compiler, assembler,
  interpreter, or model while compiling Jasterish. Apple as/ld construct the
  assembly seed; Python/Rust/QEMU are independent development/verification tools.
- Mach-O/ELF packaging, a native `jasterish` CLI, broader memory/control-flow/data
  support, and compiler self-hosting are the subsequent roadmap milestones.

## Verification

Final command: `make verify`.

| Check | Result |
| --- | --- |
| Stable test cases | 60 passed |
| Frontend/reference comparisons | 631 passed |
| Independent assembler byte comparisons | 150 passed |
| Generated machine-code executions | 150 passed, split equally across targets |
| Pinned upstream unit tests | 65 passed |
| Failures / errors / skips | 0 / 0 / 0 |
| Source fingerprints before/after | All 56 unchanged |
| Append-only specification preservation | All three pre-edit bodies preserved |
| Independent behavior and source reviews | No remaining findings |
| Git whitespace/error check | Passed |

ARM64 machine code ran natively on this Mac. x86-64 code ran in a dedicated
QEMU TCG process with an assembly-only BIOS/long-mode calling fixture; this is
machine-code execution evidence, not evidence of an ELF loader or a Jasterish OS.
Fixtures check full-width results and preserved registers/stack state. Coverage
includes full-width operands, wrapping, signed division and both trap conditions,
return ordering, missing operands, exact capacity, mixed no-ops, displacement and
frame boundaries, deterministic random programs, and unsupported-input failures.

The new report records tool paths, invocation paths, versions, hashes, host, SDK,
and Python identity. MLX-GATE-011 caught a real portability issue in that metadata
code: resolving a multicall tool symlink before invocation loses its dispatch
name. The original assertion failure and final passing regression are retained.

## Defect sensitivity

Five disposable backend mutations all produced assertion failures without setup
errors. Separate execution also demonstrated the incorrect result or missing trap:

- ARM64 addition changed to subtraction.
- x86-64 result stores all redirected to stack slot zero.
- ARM64 signed-division guards bypassed.
- x86-64 sign extension before signed division omitted.
- Return payload erased.

Production assembly was not modified by these probes. The fixture's own callee-
saved-register corruption tests also passed.

## QEMU and scope

Installed and observed running QEMU use 11.1.4. The eleven individually reviewed
advisories have upstream fixes included in this release; no upgrade was required
for them. See [QEMU security assessment](qemu-security-2026-12-15.md) for advisory
links, installed executable evidence, scope limits, and the dated minimum version.
The existing VM was not changed. Test VMs use no network, VNC, or host shares.

External project integrations are deferred as requested. Retained legacy-runner
fixture tests do not claim external kernel execution. The raw Jasterish frontend
is used here; the full NLP bridge, broad systems language, and self-hosting are
not yet implemented. No commit, push, global installation, or deployment occurred.

## Retained evidence

- Current reports: `test-reports/native.json` and `test-reports/cases.json`.
- Evidence directory: `/private/tmp/morphlex-next-stage-20261215-to_lv4i3/`.
- Final candidate: `candidate.json`, `final-state.json`, `native.json`, `cases.json`.
- Sensitivity: `mutation-results.json`, `mutation_probes.py`, `mutations/` logs.
- Metadata regression: `toolchain-proxy-original-failure.log`.
- Source and governance: saved pre-edit triad, `spec-prefix-checks.json`, `tracked.diff`.
- Independent review: `reviews.md`.
- QEMU identity: `qemu-local.json` and the dated security assessment.

HEAD remained `b98959cd0f9e5f20394ab63815a207e34ece886f`; the verified candidate
includes the authorized uncommitted and untracked source changes.
