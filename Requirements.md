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

## Amendments

### AMEND-001 - First native IR slice (2026-12-15)

The requested next compiler step extends the preceding frontend-only slice with
bounded, straight-line typed-AST lowering. It does not implement machine code.

- MLX-R7: Build a fifth macOS ARM64 executable, `jstar_ir_arm64`, that reuses the
  verified raw tokenizer, parser, and type checker. Lower empty programs, return
  values, add/subtract/multiply/divide, negate, and parser-produced no-ops into
  one `_start` function and one `entry` block. Preserve the pinned reference's
  immediate, implicit-result, missing-operand, type, and return-selection behavior.
- MLX-R8: Reject unsupported AST statements or operands and IR instruction
  capacity exhaustion with exit 2, a diagnostic, and no stdout. Support up to
  4,096 IR instructions; exact capacity succeeds. Keep the established bounded
  stdin and checked I/O contracts. Existing four executables retain their behavior.
- MLX-R9: Pin the independent upstream IR source at the existing reference
  revision. Verify the native IR dump against this source, explicit goldens,
  structural invariants, and negative/boundary cases through `make verify`.
  Preserve the earlier nine regression cases and distinguish upstream IR tests
  from actual native-stage execution.

Declarations, named/string/physical/argument operands, addressed operands,
control flow, functions, inline assembly, optimization, machine-code emission,
and linking remain later slices. The native compiler host is ARM64 macOS; the
planned machine-code target remains x86-64/ELF. ML model training is not introduced.

### AMEND-002 - Self-hosted systems language and native code (2026-12-15)

The user's clarified goal is a general-purpose Jasterish systems language that
can implement applications, libraries, its own compiler, and an entire system.
The user selected both Apple Silicon/macOS and standalone x86-64 targets.
These requirements supersede the earlier single-target roadmap where necessary.

- MLX-R10: Bootstrap with an assembly implementation, then compile a compiler
  written in Jasterish and use it to rebuild itself. No C compiler, C translation,
  Rust compiler, Python interpreter, or model inference may be required in that
  compiler execution chain. Assemblers/linkers may construct the assembly seed;
  independent development and verification tools are separate dependencies.
  Self-hosting acceptance requires the actual compiler source in this repository,
  successful same-target stage-2/stage-3 rebuilds with byte-identical binaries,
  and passing semantic tests for both rebuilt compilers.
- MLX-R11: Develop the language toward explicit data layouts, integer/bit
  operations, addressable memory, control flow, functions, modules, libraries,
  system calls, and target-specific hardware interfaces. Later system-building
  acceptance requires demonstrated allocation, atomics/concurrency, interrupt
  handling, and freestanding execution. These are requirements, not claims of
  features already implemented.
- MLX-R12: Provide native ARM64/macOS and x86-64 output, with Mach-O and ELF
  packaging respectively. A future usable `jasterish` CLI must build programs,
  report errors, and select its target explicitly. Define and test calling
  conventions and foreign-library interfaces before claiming platform-library
  compatibility. Native execution means CPU instructions generated from Jasterish;
  it does not change an existing processor's instruction set.
- MLX-R13: The next representation is directly emitted machine code for the
  AMEND-001 straight-line subset on both instruction sets. Emit one relocatable
  no-argument function body returning a 64-bit integer in x0 or rax. Arithmetic
  uses 64-bit two's-complement wrapping for add/subtract/multiply/negate; signed
  division truncates toward zero and traps on zero or MIN_I64 / -1. Void return
  and implicit halt return zero. Preserve IR return selection and no-op behavior.
- MLX-R14: Keep the existing frontend and IR interfaces unchanged. The machine
  emitters retain the 4,096-instruction bound, checked I/O, and rejection of
  unsupported constructs before stdout. Raw function bytes are an intermediate
  artifact; executable containers, entrypoints, installation, and self-hosting
  are subsequent milestones and must not be claimed by this slice.
- MLX-R15: Verify emitted bytes against an independent assembler, execute ARM64
  output natively and x86-64 output in an isolated emulator, and compare results
  with independently calculated arithmetic expectations. Cover signs, full-width
  values, implicit results, return order, capacity, failures, ABI preservation,
  repeatability, and plausible opcode/register/branch defects.
- MLX-R16: Accept this new assembly build independently of external Morphlex
  consumers. Preserve historical integration material, but defer reconnecting
  AetherOS, NNOS, ML workflows, and other projects until the compiler is
  deterministic. External projects are not this build's functional acceptance
  dependencies. Historical Rust excerpts remain development oracles only.

### AMEND-003 - Executable containers and startup (2026-12-15)

The next authorized stage packages the verified machine functions into complete
executables. The supported language subset remains the one in AMEND-001/002.

- MLX-R17: Emit an ARM64 Mach-O executable that macOS can launch directly after
  setting its executable permission. Include an entrypoint, read/execute text,
  read-only link-edit data, and a valid deterministic SHA-256 ad-hoc signature.
  Implement packaging and hashing in assembly without invoking an external
  compiler, linker, signer, or interpreter while compiling Jasterish. The ad-hoc
  signature establishes local code integrity, not a developer identity or notarization.
- MLX-R18: Emit a little-endian ELF64 x86-64 executable with explicit loadable
  segment geometry, an entrypoint, read/execute text, and a non-executable stack
  declaration. This first ELF startup profile follows the Linux process ABI:
  call the generated function and exit through syscall 60 with its result.
  A bare-metal kernel startup/runtime remains a distinct later profile.
- MLX-R19: Add two ARM64-hosted packager commands, `jstar_macho_arm64` and
  `jstar_elf_x86_64`, built by `make executables`. They consume the existing bounded
  source input on stdin and emit only complete executable bytes on successful
  stdout. Preserve all existing interfaces, failures, and instruction limits.
  Output bytes must be identical for identical source/target, independent of path
  and time. Program termination exposes the low eight result bits as process
  status; it does not print the arithmetic result. An output file's execute bit
  is set by its caller. A unified file-oriented CLI is a subsequent slice.
- MLX-R20: Verify container fields, segment boundaries/protections, startup bytes,
  unchanged function payloads, complete signature page hashes, deterministic
  output, unsupported-input failures, and exact capacity. Launch Mach-O files
  with the real macOS loader and validate them with the platform signature tool.
  Load complete ELF files through QEMU's ELF loader and exercise their entry/exit
  ABI with a documented assembly fixture. Distinguish that execution from a full
  Linux-kernel test. Check the assembly SHA-256 implementation against independent
  digests and show that corruption and plausible packaging defects are detected.

### AMEND-004 - Unified native compiler CLI (2026-12-15)

The next authorized slice exposes the existing assembly compiler as one native
file-oriented tool. It does not extend the source-language subset or claim
self-hosting, installation, or full Linux-kernel execution.

- MLX-R21: Build an ARM64/macOS `jasterish` executable with `make cli`. Support
  `jasterish build SOURCE --target arm64-macos|x86_64-linux -o OUTPUT`, allowing
  build options in either order, and `--` before a source name beginning with a
  dash. Require exactly one source, target, and output. Provide `--help`, `-h`,
  and `--version`; reject missing, duplicate, unknown, or conflicting arguments
  before filesystem mutation. Help/version return 0; detected errors return 2.
- MLX-R22: Embed both existing assembly backends and packagers in that binary,
  sharing the frontend and IR. The CLI must run from another directory with no
  sibling binaries or tool-search path. Read the source regular file completely,
  up to 262,144 bytes; reject excess input rather than compiling a prefix. Retry
  interrupted reads and handle short reads. Successful output bytes must equal
  the corresponding standalone packager for the same source and target. Preserve
  those older commands and their bounded stdin interfaces unchanged.
- MLX-R23: A successful build returns 0, writes no stdout/stderr, and atomically
  publishes an owner-readable/writable/executable output (mode 0700). Compile
  fully before creating any output staging file. Preserve an existing output on
  detected pre-publication failure. Reject an output alias of the source, output
  symlinks, and nonregular destinations. Create staging files exclusively in the
  opened destination directory, complete/check writes, permissions, sync, and
  close before rename. Clean up owned staging files on handled errors; diagnose
  cleanup failure explicitly. Do not execute the generated program. Concurrent
  successful builds may replace each other atomically. Forced termination and
  system/power failure recovery remain separate work.
- MLX-R24: Verify the real CLI on both targets, including relocated execution,
  native Mach-O launch/signature checks, QEMU ELF loading, deterministic bytes,
  help/usage failures, path handling, complete input and size boundaries, source
  alias protection, safe replacement, concurrent publication, and cleanup.
  Exercise interrupted/short I/O and publication failures through deterministic
  syscall probes, and demonstrate that plausible dispatch, truncation, or output
  handling defects are caught. Retain full-suite fingerprints and independent
  review across behavior, source structure, and filesystem safety.

### AMEND-005 - Local variables and bounded memory (2026-12-15)

- MLX-R25: Extend the assembly IR, both backends, and CLI together with local
  scalar declarations and fixed-size buffers. Support boolean, byte, short,
  integer, long, char, and arrays of long. Storage is zero-initialized, naturally
  aligned, little-endian, and bounded to 256 declarations and 65,536 bytes.
  Reject duplicate or undeclared names, unsupported types/scopes, and invalid
  sizes before emitting output. Preserve arithmetic-only IR v1 and machine bytes.
- MLX-R26: Load scalar variables in value expressions; provide explicit load,
  store, and indexed access. Signed byte/short/integer loads sign-extend;
  long uses 64 bits, char zero-extends 16 bits, and boolean normalizes to 0 or 1.
  Stores truncate to width (booleans normalize). Reject statically invalid indices
  and trap dynamic out-of-bounds accesses. Stores preserve the implicit result;
  returns capture the value at that statement under the existing return-order rule.
- MLX-R27: Support address-of and explicit typed indirect loads/stores within the
  current function's local storage arena. Scale indices by the access type, check
  overflow and the complete access range, and trap invalid pointers before access.
  Addresses are native, process-specific, and valid only during the invocation.
  Globals, heap allocation, arbitrary host memory, and pointer escape analysis
  remain later work; this bounded profile is not a general memory safety claim.
- MLX-R28: Verify widths, layout, zeroing, aliasing, bounds, symbol and instruction
  capacities, error preservation, and deterministic compilation with an independent
  semantic model and assembler. Execute both targets and the public CLI, retain all
  earlier stable test IDs, demonstrate defect detection, and obtain fresh review.

### AMEND-006 - Control flow, functions, and immediate returns (2026-12-15)

The user explicitly selected immediate returns everywhere. This supersedes the
previous last-return-wins/deferred-return behavior in AMEND-001 through 005.

- MLX-R29: `return` immediately exits the current function, or the top-level
  program. Return values are 64-bit integers; void return and fallthrough yield
  zero. Continue validating unreachable source before publishing any artifact.
  Existing programs whose return is last retain their results.
- MLX-R30: Implement signed comparisons (`compare` means not-equal, `equal`,
  `less`, `greater`), conditional/else branches, while loops, and the existing
  parser's for-loop desugaring. Comparisons yield 0/1; other condition values use
  nonzero truth. Reevaluate loop conditions, execute only the chosen branch, and
  define `it`/`that` as the latest executed result in the current invocation.
- MLX-R31: Implement top-level named functions, forward calls, zero through six
  typed scalar parameters, original-value `argument N`, and recursive/mutually
  recursive calls. Keep function-local names and storage isolated; each invocation
  starts with zeroed local storage and an implicit result of zero. Calls return a
  full 64-bit value and preserve the caller's frame and target ABI.
- MLX-R32: Bound function count, structural nesting, call depth, IR records, and
  storage; reject duplicate functions/parameters, unknown callees, wrong arity,
  invalid argument indices, nested definitions, and unsupported constructs before
  output. Runtime call-depth exhaustion must trap. Existing checked local-memory
  semantics remain, including current-frame-only indirect access; globals, foreign
  calls, borrowed buffers, heap allocation, and function pointers are later work.
- MLX-R33: Extend both machine backends and the existing CLI/packagers together.
  Emit and resolve all internal branches/calls directly in assembly, with checked
  fixup ranges and deterministic bytes. No production C compiler, assembler,
  interpreter, or linker invocation is introduced by compilation.
- MLX-R34: Verify actual branch/loop/call execution, early returns, runtime implicit
  results, recursion, parameter widths, ABI/frame isolation, boundaries and
  failures on both targets. Use independent AST semantics and symbolic assembler
  expectations, preserve stable test identities, demonstrate defect detection,
  retain candidate fingerprints, and obtain independent review.
