# Morphlex verification design

Authority: `Requirements.md`. Existing pipeline design: `PIPELINE.md`.

The assembly programs remain the runtime implementation. A Python standard
library harness builds them into a temporary directory and drives their public
stdin/stdout interfaces with bounded subprocess execution. Expected results come
from pinned upstream Rust logic and documented golden cases. An offline Rust
reference executable exposes only the compiler stages under test; its adapter
normalizes output to the assembly dump format and implements the documented
FNV-1a hash substitution.

The test runner enumerates stable case IDs and checks the case catalog before
execution. Dedicated fault probes demonstrate that missing IDs, duplicate IDs,
duplicate test definitions, wrong output, process failure, and missing setup
cannot silently pass. Reports identify source fingerprints and distinguish
build, setup, and behavior failures.

The existing AetherOS runner remains a separate integration entry point. Its
parser and reporting logic can be tested without a kernel, but full kernel
execution requires an actual external build and emulator. The native Morphlex
verification command must not pretend to execute those absent components.

Git publication uses a feature branch based on the signed remote baseline. The
original unsigned commit remains reachable on its original branch and a named
backup. A new signed commit records that provenance. Generated artifacts remain
available locally and are ignored by Git. Repository protections are unchanged.

## Amendments

### AMEND-001 - Straight-line IR design (2026-12-15)

Requirements MLX-R7 through MLX-R9 own this slice. The new assembly entry source
includes the existing typed frontend with an assembly-time downstream hook, so
tokenization, parsing, type checking, and checked I/O are shared rather than copied.
The original typed executable continues to emit its existing typed-AST dump.

Lowering materializes a bounded array of IR instruction records plus a terminator
before serializing any stdout. It maintains monotonically allocated virtual
registers and the most recent result register. Unsupported constructs fail the
whole IR invocation. Parser recovery and type annotation remain inherited behavior;
this slice is not a stricter source-language validator.

The Rust oracle includes the exact pinned upstream lowerer. Its IR adapter only
serializes the supported contract and rejects other IR shapes. Expected instruction
and terminator semantics come from that upstream code and hand-written examples.
The full source is retained so later slices can extend parity without silently
substituting another upstream revision.

### AMEND-002 - Bootstrap architecture and two machine backends (2026-12-15)

Requirements MLX-R10 through MLX-R16 define the expanded mission. The canonical
requirements remain in Requirements.md; TODO.md owns the staged implementation
roadmap. The implementation sequence is assembly seed, executable Jasterish
programs, compiler written in Jasterish, and verified self-rebuilds. Platform
libraries and freestanding system services follow explicit capability tests.

Keep one source-language frontend and IR contract with separate ARM64 and x86-64
instruction encoders. The first code emitters run on the current ARM64/macOS host
and consume the materialized IR through an assembly-time hook before text dumping.
They emit binary function bodies without invoking another compiler or assembler.
Existing typed and IR dump executables keep their own interfaces.

Use one eight-byte stack slot per virtual register in this first backend slice.
Preserve the target ABI's callee-saved registers and stack alignment, and restore
the caller's stack on return. This deliberately simple allocation makes register
identity, arithmetic behavior, and code bytes directly testable. Optimization
waits until execution semantics are established. IR type annotations do not yet
imply narrow machine arithmetic or a complete storage-layout policy.

An independent assembler checks instruction encodings. Assembly-only execution
fixtures call generated code and expose full-width results. The x86-64 fixture
runs under patched QEMU with no network, VNC, or host directory shares. QEMU is
verification infrastructure, not part of the compiler or its bootstrap chain.
Executable containers, a native command-line driver, and runtime services are
separate later implementation steps.

Determinism is measured per target with fixed inputs and recorded toolchain
identity. ARM64 and x86-64 programs must agree semantically; their binary bytes
will differ. Self-hosting compares successive compiler binaries for the same
target and configuration and also checks their behavior. Matching bytes alone
does not establish language correctness or a complete operating system.

### AMEND-003 - Direct executable packaging (2026-12-15)

Requirements MLX-R17 through MLX-R20 own this slice. A compile-time hook after
machine-code generation selects packaging before stdout is flushed. Each new
entry source selects its target backend and packager; existing raw machine-code
commands still emit exactly their earlier function bytes.

Packaging moves the completed function backward-to-forward-safe within the
existing bounded output buffer to reserve header/startup space. It then writes
headers, a small target-specific call/exit stub, and required padding. All sizes
are checked before moving or appending bytes. The generated function is unchanged.

Mach-O uses the standard macOS dynamic loader and System library startup contract,
LC_MAIN, a protected zero page, executable text, and read-only link-edit data.
The program body calls no library function. A scalar assembly SHA-256 routine
hashes every code page into a canonical ad-hoc CodeDirectory. There is no signing
key, signing-service call, timestamp, UUID, or filename-dependent identifier.
This preserves the no-C-compiler bootstrap while accepting normal OS startup.

ELF uses one read/execute PT_LOAD segment, PT_GNU_STACK with read/write permissions,
and a Linux-ABI exit stub. The test-only long-mode fixture lets QEMU load the actual
ELF segments, jumps to the ELF entrypoint, and handles the exit syscall. It is an
explicit ABI adapter, not a Linux kernel or the future Jasterish operating system.

Verification combines independent structural parsing, existing assembler/function
oracles, Python SHA-256 and published vectors, macOS launch/signature validation,
and the QEMU ELF-loading interface. Invalid signatures, entrypoint corruption,
segment-size mistakes, and arithmetic traps must not be mistaken for successful
program execution. External integrations remain deferred.

### AMEND-004 - Native CLI and output transaction (2026-12-15)

Requirements MLX-R21 through MLX-R24 own this slice. `jasterish.s` includes one
frontend/IR implementation and both target encoders/packagers. A validated target
selects small runtime dispatch branches; standalone stage binaries retain their
compile-time selection. The CLI does not launch a shell, subprocess, compiler,
linker, signing tool, or interpreter to compile source.

The CLI has four phases: validate arguments, read a bounded complete regular file,
compile in memory, and publish an executable. The frontend begins at its shared
tokenization entry after CLI input loading. The existing final flush redirects
to publication only in CLI builds. Unsupported source fails before output work.

Publication anchors operations to one opened parent-directory descriptor. Check
the destination without following its final symlink, including device/inode
comparison with the source. Create a private staging file with exclusive creation
and no-follow flags, write the complete image, set mode 0700, sync and close it,
then rename within that directory. Rename is the commit point; no fallible
post-commit operation changes a successful build into a reported failure. The
process closes remaining descriptors on exit. Existing output replacement never
opens the destination for truncation. This is atomic visibility, not a guarantee
of recovery from arbitrary process termination, power loss, or adversarial changes
to a caller-controlled directory.

Track owned descriptors and staging-file ownership explicitly. Cleanup unlinks
only the staging name successfully created by this invocation. A pre-existing
name collision is never deleted. Handle ordinary syscall errors with a specific
diagnostic and status 2; cleanup diagnostics do not recurse. Reading/statting the
source and compiling occur before staging, so frontend failures cannot strand an
output file. The full read loop and output transaction are CLI-only contracts.

Verification reuses the existing independent assembler, format parser, digest,
native loader, and ELF fixtures. Additional subprocess tests inspect output bytes,
exit status, permissions, input preservation, directory contents, and failure
cleanup. A test-only syscall adapter intercepts the CLI syscall boundary; it can
perform real short transfers or inject faults while keeping the production CLI
free of fault hooks. Mutation probes run in disposable copies.

### AMEND-005 - Stack storage and explicit memory operations (2026-12-15)

The next slice resolves names sequentially into a bounded local table. Declarations
reserve naturally aligned storage; scalar references lower to immutable load
results. Consequently a return captures its selected value even when later stores
execute. Store and declaration do not change `it`/`that`. All local storage and
padding is zeroed on function entry, including storage declared later in the
straight-line source. Named accesses check their object's element count. Typed
indirect accesses check the complete local arena, allowing byte aliasing between
objects and alignment padding; they do not enforce per-object provenance.

Stack slots for immutable virtual registers precede the local arena. Keep existing
vreg offsets and arithmetic encodings unchanged. The backends add runtime bounds
checks and width-specific loads/stores, using caller-saved scratch registers only.
No executable data section or packaging change is required. New memory IR uses
version 2; unchanged arithmetic-only programs keep version 1. Independent tests
model memory as bytes and use symbolic assembly, never generated output as an
expected result. Existing Rust frontend snapshots remain pinned development
oracles, not production dependencies.

### AMEND-006 - Structured execution and native calls (2026-12-15)

Immediate returns replace the bootstrap's deferred selection rule by explicit
user decision. The existing compact IR v1/v2 representation remains for programs
without structured operations or statements after return; their tail returns
already have immediate behavior. Structured operations, function definitions,
calls, comparisons, or an early top-level return select IR v3. This is an internal
representation choice, not a source-language mode or a difference in semantics.

Lower complete typed ASTs before emitting any bytes, including unreachable
statements. Collect top-level function signatures first to resolve forward calls.
Each function has its own temporary IDs, name-lookup interval, local layout and
record interval. Structured regions become explicit conditional/unconditional
branches. The existing local-memory operations and arithmetic encoders remain
shared. A hidden accumulator slot gives `it`/`that` runtime semantics across joins
and loop iterations; implicit scalar loads and stores do not change it.

Generated functions use separate native stack frames. Incoming arguments are
captured before local zeroing can clobber argument registers. Named parameters
use ordinary typed local storage initialized from those captured values. A hidden
call-depth value is captured in each frame and checked on callee entry. Both
backends emit fixed-size branch/call placeholders and patch relative offsets only
after all function/record addresses are known. No output is published before
validation and fixups complete. The entry function remains first for both existing
packagers; function bodies follow in source-definition order.

Independent tests interpret the typed AST for behavior and separately lower it
into the documented IR/assembler representation. They cover nested control flow,
branch-specific side effects, loop progress, reentrant local frames, forward and
mutual recursion, early return from nested regions, limits, and deliberate
branch/argument/depth defects. Pinned historical Rust sources remain unchanged.
