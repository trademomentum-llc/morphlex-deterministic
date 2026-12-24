# Executable packaging validation - 2026-12-15

Scope: Requirements.md AMEND-003, MLX-R17 through MLX-R20. Existing raw-codegen
and frontend contracts remain in force. External Morphlex consumers are deferred.

Candidate: branch `fix/signed-lexer-publication`, HEAD
`b98959cd0f9e5f20394ab63815a207e34ece886f` plus the dirty source set identified by
`candidate.json` in the evidence directory below. Earlier work is preserved.
The three specification files preserve their complete pre-stage bytes and append
AMEND-003; no historical amendment was rewritten.

## Implemented behavior

- `make executables` builds two ARM64-hosted assembly compilers.
- `jstar_macho_arm64` emits a directly runnable ARM64 Mach-O with RX text,
  read-only linkedit, a normal dyld/libSystem startup, and an embedded SHA-256
  ad-hoc signature computed by scalar assembly. No external signing step is used.
- `jstar_elf_x86_64` emits an x86-64 ELF64 process image with RX PT_LOAD and
  non-executable GNU-stack declaration. Its initial startup uses Linux syscall 60.
- Both preserve the existing raw function payload, instruction limit, stdin/stdout
  contract, error handling, and deterministic bytes. The result is exit status
  `result & 255`; programs do not print arithmetic results.
- The bootstrap is assembled/linked with Apple tools. Compiling source through
  either resulting packager invokes no compiler, linker, signer, interpreter,
  or cryptography library.

## Current verification

`make verify` passed 68 stable cases, 631 frontend/reference comparisons, 150
independent machine-function byte comparisons and 150 raw-function executions,
36 packaged executable comparisons and 36 packaged executions, and 17 SHA-256
vectors. The reference binary's 65 upstream tests also passed. There were no
failures, errors, or skips. All source fingerprints remained unchanged during
the run. Eight new stable cases are MLX-PKG-001 through MLX-PKG-008.

The cases cover complete headers, segment boundaries/protections, independent
assembler-derived startup and function bytes, every signature page digest,
empty/default/negative/full-width returns, result truncation, exact 4,096-record
capacity including maximum-footprint division, page boundaries, rejected input with empty stdout, deterministic output
from relocated binaries with no tool search path, division traps, and corrupted
headers/payloads/signatures. Existing closed-descriptor checks now cover all nine
production compilers. SHA-256 vectors include empty, abc, one million a bytes,
padding boundaries, and code-page boundaries.

Mac outputs pass `codesign --verify --strict` and launch through the actual macOS
loader. ELF outputs are loaded as ELF images by QEMU, with no force-raw injection.
An assembly boot adapter supplies only the Linux exit ABI. This demonstrates
ELF segment loading and entry/exit behavior; full Linux-kernel execve, user-mode
privilege transitions, and actual Linux stack-permission enforcement are not
claimed. The ELF header's stack/protection declarations are checked structurally.

The demo built by the public Make target is `.build/add.macho`. It independently
passes signature verification and returns process status 3 for
`add 1 2 return it`. `.build/add.elf` is also retained.

## Defect sensitivity

All five disposable source mutations were rejected by the existing tests and
also checked across a separate runtime/platform boundary:

| Mutation | Test detection | Independent consequence |
| --- | --- | --- |
| Mach-O call offset +4 bytes | Startup instruction mismatch | Valid signature, native SIGBUS |
| Mach-O hash-slot count minus one | CodeDirectory field mismatch | Platform signature rejection |
| SHA-256 round constant flipped | 17 digest assertion failures | Platform signature rejection |
| ELF file/segment truncated one byte | Function payload mismatch | Guest fault, no successful exit |
| ELF exit syscall 60 changed to 39 | Startup instruction mismatch | Exit adapter rejects syscall |

Format mismatches raise intentional validator ValueErrors in those disposable
runs; these are semantic detections, not test setup/build failures. The source
candidate was unchanged before and after all probes. Afterward, review added
the two maximum-footprint division subcases to MLX-PKG-004 and the full suite
passed again. The mutation-tested production files and test methods were unchanged;
their original candidate/evidence is retained under `before-max-footprint/`.

## Documentation correction

The structure review found that the original README command sequence continued
through chmod and execution after a compiler failure. A real zsh reproduction
with `return unknown` confirmed an empty executable file and an attempted launch;
on this host the final reported status was 126 rather than the compiler status 2.
The corrected `&&` chain now reports 2 without making the empty output executable,
and the successful path reports 3. Evidence is retained in
`cli-guard-original-failure.json` and `cli-guard-results.json`. The full 68-case
suite then passed again against the final source fingerprint set. This was one
remediation round; production code did not change.

## Limits and remaining work

Supported language remains the straight-line arithmetic/return subset. A unified
file-oriented CLI, variables and memory, control flow, functions, freestanding
startup/runtime, and self-hosting remain later work. Ad-hoc signing provides
local code integrity, not developer identity or notarization. The format declares
macOS 11 as its baseline; only the host version recorded below was runtime-tested.
No external project, existing VM, commit, push, installation, or global Git/signing
configuration was changed. QEMU use retains the previously reviewed 11.1.4 minimum;
this stage does not claim a fresh exhaustive vulnerability audit.

The named portfolio-wide specification checker is unavailable in the local
Structure checkout, as recorded in the previous stage. This stage verifies the
three local specification prefixes and requirement/test traceability; it does
not attest that unrelated portfolio seal checks pass.

## Evidence and references

Evidence directory: `/private/tmp/morphlex-packaging-20261215-j7mefxtr/`.
`native.json`, `cases.json`, and `candidate.json` bind the full result to source
fingerprints. `bin/` retains the verified tools. `mutation-results.json`, the
mutation driver, and `mutations/` retain semantic failures and independent runtime
observations. `cli-smoke.json` records the Make-built sample and platform verifier.
Independent review results are recorded in `reviews.md`: both reviewers passed
the final candidate with no remaining findings. One documentation correction was
verified and reviewed; production code required no remediation. Final source and
report freshness is recorded in `final-state.json`.

Format references: [Apple loader definitions](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h),
[Apple signature structures](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/cs_blobs.h),
[Apple code signing hashes](https://developer.apple.com/documentation/technotes/tn3126-inside-code-signing-hashes),
[ELF loading](https://refspecs.linuxfoundation.org/elf/elf.pdf),
[QEMU generic loader](https://www.qemu.org/docs/master/system/generic-loader.html),
and [FIPS 180-4](https://csrc.nist.gov/pubs/fips/180-4/final).

Recorded host/tool environment:

```json
{
  "host": {
    "system": "Darwin",
    "machine": "arm64",
    "release": "27.2.0",
    "macos": "27.2.1"
  },
  "execution_environment": {
    "qemu": "/opt/homebrew/Cellar/qemu/11.1.4/bin/qemu-system-x86_64",
    "qemu_version": "version 11.1.4",
    "qemu_security_review": "2026-12-15",
    "qemu_minimum": "11.1.4"
  },
  "source_fingerprints": 63
}
```
