# Unified Jasterish CLI validation - 2026-12-15

Scope: Requirements.md AMEND-004, MLX-R21 through MLX-R24. Existing arithmetic,
frontend, IR, codegen, and executable contracts remain unchanged. External
Morphlex consumers, self-hosting, installation, and publication are deferred.

Candidate: branch `fix/signed-lexer-publication`, HEAD
`b98959cd0f9e5f20394ab63815a207e34ece886f` plus the dirty inputs in `candidate.json`.
The stage changes 26 files. All 84 source fingerprints match the full test report;
13 existing historical .jstr files are newly monitored, not edited or executed.
All three pre-stage specification files remain exact prefixes with AMEND-004
appended. Earlier uncommitted work and Git history are preserved.

## Implemented interface

`make cli` builds `.build/jasterish`, one ARM64/macOS assembly binary containing
both backends and packagers. Public command:

```text
jasterish build SOURCE --target arm64-macos|x86_64-linux -o OUTPUT
```

The CLI provides help/version, explicit target/source/output validation, complete
regular-file reads up to 262144 bytes, rejection of excess input, and independent
execution from other directories without sibling tools or a tool search path.
The existing nine standalone stage interfaces are preserved. Shared frontend/IR
hooks and small runtime dispatch branches select the target. Packaging bodies
are shared includes instead of duplicated implementations.

Compilation completes in memory before output staging. Parent-directory-relative
syscalls anchor publication. Exclusive/no-follow staging starts at mode 0600;
checked complete writes, mode 0700, fsync and close precede the atomic rename.
Source device/inode aliases, symlink output, and nonregular output are rejected.
Handled pre-publication failures preserve existing output and remove owned
staging; cleanup failure is diagnosed with the retained staging filename.
Success returns 0 silently. Help/version return 0 with stdout; detected failures
return 2 with best-effort stderr. Generated programs are never run by the compiler.

## Verification

The full `make verify` suite passed 82 stable cases, with zero failures, errors,
or skips and unchanged source fingerprints during execution. Evidence includes:

- 631 frontend/reference comparisons and all 65 upstream reference unit tests.
- 150 independent raw-machine-byte comparisons and 150 generated-function runs.
- 36 independent packaged-file comparisons and 36 packaged-file runs.
- 17 assembly SHA-256 vectors.
- 18 independent CLI output comparisons and corresponding program executions.
- Fourteen new stable cases MLX-CLI-001 through MLX-CLI-014, including argument
  errors, literal/space/dash paths, relocation with no PATH tools, exact byte
  limits, last-token preservation, source aliases, symlinks/FIFOs/directories,
  source/output preservation, concurrent builds and closed standard descriptors.
- Eighteen test-only syscall adapters exercise short/interrupted transfers,
  read/stat/close errors, zero and partial failed writes, output chmod/fsync/close/
  rename/create failures, staging collisions/exhaustion and cleanup failure.

The adapters replace one checked CLI syscall boundary in disposable test builds.
Production has no test adapter or conditional fault hooks. Successful test
transfers/filesystem operations remain real. Failed writes are injected after
actual partial writes, so cleanup and preservation assertions exercise real files.

Independent format parsing and assembler output check the CLI artifacts, in
addition to byte equality against standalone packagers. Mac outputs pass Apple's
signature verifier and run through the native loader. ELF outputs execute via
QEMU's ELF loader and the existing assembly exit-ABI adapter; this does not claim
full Linux-kernel execve or protection enforcement.

The actual README command was executed using `/bin/zsh`. Its source is the tracked
`examples/add.jstr`; the resulting `.build/add` passed strict signature verification
and exited 3. The same make-built CLI produced `.build/add.elf`. Artifact paths,
permissions, sizes and hashes are retained in `cli-smoke.json`.

## Defect sensitivity

All five disposable source mutations produced assertion failures, with no test
setup/errors, and an independently observed wrong result:

| Mutation | Regression detection | Independent observation |
| --- | --- | --- |
| Invert target dispatch | 10 byte/target assertion failures | file identifies ELF for an arm64-macos request |
| Accept oversized source prefix | 1 error-contract assertion failure | Existing output replaced; generated program exits 0 |
| Treat short read as EOF | 2 output assertions | Program exits 0 instead of 73 |
| Ignore write error | 4 failure/preservation assertions | Status 0 publishes an 8-byte partial image over existing output |
| Remove source-alias guard | 1 alias-protection assertion | Source is replaced by executable bytes |

Mutant source, binaries, logs, and the driver are retained under `mutations/` and
in `mutation_probes.py`/`mutation-results.json`. All source candidate fingerprints
were unchanged before and after these probes. None of the mutations touched the
working repository.

## Limits and remaining work

The source-language subset remains straight-line arithmetic and returns. Named
storage, addressing, control flow, functions, runtime services and self-hosting
are later stages. The compiler host is ARM64/macOS; x86-64 is an output target.
Output is owner-only executable (0700). Atomic visibility and handled-error
cleanup do not promise recovery from process termination, power failure, or
adversarial replacement inside a caller-controlled directory. Interrupted/killed
builds may leave a staging file. No global installation, shell configuration,
existing VM, external project, commit or push was changed.

The configured portfolio specification checker remains absent from the local
Structure checkout. Local append-only prefix and requirement/test checks pass;
this report does not attest that unrelated portfolio seal checks pass. No remote
publication gate or exhaustive new QEMU vulnerability audit is claimed.

## Evidence

Evidence directory: `/private/tmp/morphlex-cli-20261215-yyash495/`.
`candidate.json`, `native.json`, and `cases.json` bind the full suite to source.
`bin/` retains the built compilers, reference, fixtures and fault adapters.
`cli-smoke.json` binds the public Make/README command to its actual output.
Independent review and final freshness are retained in `reviews.md` and
`final-state.json`. Both independent reviews passed with no actionable findings;
all five review axes are covered, all 84 final fingerprints match, and no
remediation rounds were required. The hash-verified pre-CLI assembly is retained
in `before-source/` for mechanical comparison.

Platform references: [XNU syscall definitions](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/syscalls.master)
(blob c08a74c6db77561e0c6f37b82f3efea71c87b673), the installed macOS SDK
`sys/fcntl.h` and `sys/stat.h`, and [Apple rename semantics](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/rename.2.html).

Recorded environment:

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
  "source_fingerprints": 84
}
```
