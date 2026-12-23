# Morphlex deterministic compiler stages

The goal is a general-purpose Jasterish systems language, bootstrapped in assembly
and eventually able to compile its own compiler. Both ARM64/macOS and standalone
x86-64 are target platforms. Applications, libraries, and complete systems are
the intended scope; these capabilities are developed and verified in stages.
See Requirements.md AMEND-002 and the current roadmap in TODO.md.

This checkout contains the macOS ARM64 Morphlex vectorizer and JStar raw
tokenizer, parser, and type checker. See `PIPELINE.md` for the complete compiler
design and the three specification files for the current supported scope.
The native IR slice adds straight-line arithmetic and returns after the typed
frontend. Two assembly backends emit raw ARM64 and x86-64 function bodies, and
two packagers turn them into Mach-O and ELF executables. The native `jasterish`
CLI combines both targets in one assembly compiler. The self-hosted compiler
remains a later milestone. Executable scope is defined in AMEND-003 and the CLI
contract in AMEND-004. AMEND-005 adds local variables, fixed-size buffers,
width-specific memory access, and checked local pointers to both backends.
AMEND-006 adds structured control flow and native function calls with immediate returns.

## Verify the changes

On an Apple Silicon Mac with Xcode Command Line Tools, Python 3, and a Rust
compiler supporting the 2024 edition, plus QEMU 11.1.4 or newer:

```sh
make verify
```

This rebuilds all ten ARM64-hosted programs, assembles the earlier Linux x86-64 source,
compiles the independent reference, runs its 65 upstream unit tests, and checks
the native programs against it. It also checks documented golden outputs,
numeric boundaries, strings, comments, control flow, malformed input, nested and
long inputs, and test-runner failure handling. No packages are downloaded.
Regressions cover token-capacity exhaustion, contraction/hyphen combinations,
long clitic flags, and failed or interrupted I/O. Closed-descriptor tests run
the actual native executables; deterministic syscall fault probes additionally
check retry behavior, partial writes, EOF, and zero-progress failures. IR cases
cover reference parity, explicit goldens, register invariants, deterministic
output, unsupported constructs, and instruction-capacity boundaries.
Machine-code cases compare bytes with independent assembler output, execute
ARM64 code on the Mac and x86-64 code under QEMU, and check full 64-bit results,
ABI preservation, division traps, frame/displacement boundaries, and repeatability.
Executable cases parse segment geometry and protections, compare startup and
payload bytes with independent assembler output, verify every code-page hash,
and check the scalar assembly SHA-256 routine against published and independent
digests. Mach-O programs pass `codesign --verify --strict` and run directly on
macOS. QEMU loads whole ELF files and executes their entrypoints using a test-only
assembly adapter for Linux syscall 60; this is not a full Linux-kernel test.
Corrupted headers, payloads, and signatures are rejected by the verification cases.
CLI cases exercise its real argument interface and filesystem effects: complete
bounded source reads, independent target output checks, relocated execution,
executable permissions, source aliases, exclusive staging, atomic replacement,
concurrent builds, and cleanup. Test-only syscall probes exercise interruptions,
short transfers, zero progress, and read/write/stat/chmod/sync/close/rename failures.
Memory cases use an independent byte-array model and symbolic assembler,
including poisoned stacks, width/sign boundaries, aliasing, invalid pointers,
capacity limits, and CLI failure preservation.
Control-flow cases interpret the typed AST independently, compare branch/call
bytes with assembler output, and exercise nested regions, early returns, argument
registers, recursion, frame isolation, limits, and public CLI publication.
QEMU tests use a local assembly boot fixture without network, VNC, or host shares.
The minimum version records the security review of 2026-12-15; it is not a
substitute for reviewing newly published advisories before future emulator use.

The harness writes `test-reports/native.json` and the generated case catalog
`test-reports/cases.json`. Build outputs and reports are ignored by Git. The
Linux variant receives an assembly check, not a Linux runtime claim.

`test/run_tests.py` is the separate AetherOS integration runner. It requires a
real `jasterish-microkernel` and `emulators` installation. Its CLI and reporting
are regression-tested with explicit fixtures; those checks do not boot a kernel.
Use `python3 test/run_tests.py --help` for its external-root option.
External projects are deferred from this new assembly build. Their retained
fixture tests do not make those projects dependencies of compiler execution.

## Use the native Jasterish CLI

```sh
make cli &&
.build/jasterish build examples/add.jstr --target arm64-macos -o .build/add &&
.build/add
echo $?
```

The example source adds 1 and 2. The final line prints `3`, the generated program's
exit status. A successful compilation itself returns 0 and prints nothing.
The CLI sets the output's executable permission automatically.

Build the same source for x86-64 Linux with:

```sh
.build/jasterish build examples/add.jstr --target x86_64-linux -o .build/add.elf
```

The compiler runs on this Apple Silicon Mac for either target. The ELF file uses
the Linux exit ABI and cannot launch directly in macOS. ELF runtime verification
here uses the documented QEMU exit-service adapter, not a full Linux kernel.

Use `.build/jasterish --help` or `--version` for command information. `build`
requires one source, `--target`, and `-o`; options can come before or after the
source. Use `--` before a dash-prefixed source name, with options before `--`:

```sh
.build/jasterish build --target arm64-macos -o .build/add -- ./examples/add.jstr
```

The CLI reads a regular source file completely, up to 262,144 bytes, and rejects
larger files. It compiles in memory before creating an output staging file. On
success it atomically replaces a regular output with a completed executable,
mode 0700 (owner read/write/execute). Detected failures before publication preserve
the existing output and return 2; handled errors remove owned staging files or
report a cleanup failure. Input aliases, output symlinks, and nonregular output
files are rejected. Input symlinks to regular files are supported. Paths named
`-` are literal filenames, not stdin/stdout aliases.

The resulting compiler binary can be copied and run from another directory; it
contains both backends and needs no sibling compiler binaries or tools on `PATH`.
It does not run the generated program. Forced termination can leave a staging
file; recovery after termination or power loss is outside this slice.

## Variables and memory

```sh
make cli &&
.build/jasterish build examples/memory.jstr --target arm64-macos -o .build/memory &&
.build/memory
echo $?
```

This example exits with status `42`. Its variables, buffer, and pointer are all
compiled directly to native instructions. The same source supports
`--target x86_64-linux`.

```text
integer counter
byte buffer 4
store 40 into counter
add counter 2
store it into buffer at 2
load from buffer at 2
return it
```

Locals start at zero. Supported storage widths are boolean/byte (1 byte),
short/char (2), integer (4), and long (8). Byte, short, and integer loads are
signed; char is unsigned; booleans normalize to 0 or 1. Stores truncate to the
chosen width. `array 4 values` reserves four long elements. Variable names are
case-insensitive, must be declared before use, and cannot be redeclared.

`at` selects an element (default 0). Literal out-of-range indices fail compilation;
invalid dynamic indices trap when the program runs. `addressof buffer` obtains a
local pointer. Use `load byte through pointer at 2` or
`store byte 42 through pointer at 2` for explicitly typed indirect access.
Pointers are checked against this function's entire local arena, including
alignment padding; they remain valid only during that invocation. The limits
are 256 locals and 64 KiB of local storage. Globals and heap allocation come later.

Scalar names in arithmetic and returns load their current value. Stores preserve
`it`/`that`; loads, arithmetic, and address-of replace it. A return immediately exits the current function, or the program at top level.
Statements after it are still validated at compile time but do not execute.
This replaces the earlier bootstrap behavior that kept running after return.
The existing raw parser treats newlines as whitespace. Declare locals first, or
use `end` before a declaration following arithmetic to end its operand list.
Bare nouns retain the frontend's implicit integer declaration behavior; use
explicit types in new source for clarity.

## Control flow and functions

```sh
make cli &&
.build/jasterish build examples/control-flow.jstr --target arm64-macos -o .build/control-flow &&
.build/control-flow
echo $?
```

Expected status: `42`. This example sums 1 through 6 in a function and doubles
its result. The same source builds with `--target x86_64-linux`.

```text
define twice with long value
    multiply value 2
    return it
end

call twice 21
return it
```

Functions support zero through six scalar parameters, forward calls, recursion,
and full 64-bit return values. Named parameters use their declared storage widths;
`argument 0` accesses the original incoming value. Each invocation has separate
zero-initialized locals and starts with `it` equal to zero. To start a function
body with a local declaration after parameters, write `a long total`: the leading
`a` distinguishes the declaration from another parameter in the existing parser.

Use `if equal X Y ... else ... end`, `while less X Y ... end`, or
`for index from 0 to 10 ... end`. The for loop excludes its upper bound. Its
existing parser requires literal bounds and uses a signed 32-bit induction local,
so use a long local and `while` for wider counters. `compare X Y` means **not equal**;
`less` and `greater` compare signed 64-bit values. Conditions use nonzero truth.
Every executed condition updates `it`, including the final false loop condition.

`return` exits immediately everywhere. For example, `return 42 divide 1 0` exits
with 42 and never divides. Fallthrough and a return without a value yield zero.
Unreachable source still must be valid. There may be 64 functions including the
entry, 64 nested regions, and 64 active invocations; excessive call depth traps.
Local pointers remain restricted to the current invocation's arena. Globals,
foreign calls, and borrowing a caller's buffer remain later work.

## Run the first IR stage

```sh
make ir
printf 'add 1 2 return it\n' | .build/jstar_ir_arm64
```

The result is a versioned IR dump containing one addition and a return of virtual
register 0. Supported raw instructions are `add`, `subtract`, `multiply`, `divide`,
`negate`, and `return`, with immediate operands and implicit `it`/`that` results.
Parser-produced no-ops such as a stray `end` are retained. The raw tokenizer does
not recognize `modulo`, `not`, or `nop` as operation keywords.

The compiler accepts up to 4,096 IR records, including declarations and implicit
variable loads. Memory programs emit IR v2; arithmetic-only programs retain IR v1 when their
return is last. Structured programs and early returns emit IR v3.
Strings, floating-point storage, globals, and foreign calls remain
unsupported and fail with exit 2 and no dump. This command lowers IR; it does not
execute the source program.

## Generate the next representation

```sh
make codegen
printf 'add 1 2 return it\n' | .build/jstar_codegen_arm64 > .build/add.arm64.bin
printf 'add 1 2 return it\n' | .build/jstar_codegen_x86_64 > .build/add.x86_64.bin
od -An -tx1 .build/add.arm64.bin
```

Both compiler commands run on this Apple Silicon Mac. The suffix selects the
instruction set they emit. Output is a binary, no-argument function returning
the result in x0 or rax. Use the packagers below for a file the OS can launch.
`make verify` calls these raw function bodies
through assembly fixtures and checks their actual execution on both targets.
Neither emitter invokes C, Rust, Python, another compiler, or an assembler.

Arithmetic currently uses signed 64-bit values. Add/subtract/multiply/negate
wrap at 64 bits. Division truncates toward zero and traps on division by zero
or MIN_I64 / -1. Immediate returns, existing arithmetic operand defaults, no-ops,
unsupported-construct errors, and the 4,096-instruction limit are preserved.

## Build and run a complete executable

```sh
make executables &&
printf 'add 1 2 return it\n' | .build/jstar_macho_arm64 > .build/add.macho &&
chmod +x .build/add.macho &&
.build/add.macho
echo $?
```

The final line prints `3`, the program's exit status. The program itself prints
nothing. Exit status exposes the low eight bits of the signed 64-bit result.
Check that the compiler succeeds before executing its output file.

The Mach-O packager writes its entrypoint and SHA-256 ad-hoc signature directly
in assembly. It needs no separate signing step. This signature provides local
code integrity; developer identity signing and notarization are separate topics.
The generated program uses the normal macOS dyld/libSystem startup path and an
assembly exit syscall. The bootstrap build uses Apple's assembler and linker;
compiling Jasterish invokes neither those tools nor a C compiler or interpreter.

To produce an x86-64 ELF executable with the Linux process exit ABI:

```sh
printf 'add 1 2 return it\n' | .build/jstar_elf_x86_64 > .build/add.elf
```

Run that file on x86-64 Linux after setting its execute bit. It cannot launch
directly in macOS. The repository verifies ELF loading and startup in isolated
QEMU; full Linux-kernel execution remains unverified here. A freestanding kernel
startup profile remains a later slice. The unified file-oriented CLI above uses
these same packagers internally.

Both packagers retain the supported language subset and bounded stdin contract.
They emit identical bytes for identical source and target, without timestamps,
random identifiers, or output-path-dependent metadata.

## Native input and failure behavior

Assemble from the repository root so the ARM64 sources can include
`native_io.inc`. The nine standalone stages use one successful stdin read of at most 262,144
bytes, retrying an interrupted read. Use a regular stdin file when the complete
bounded input must be available. Bytes beyond that read are not consumed;
streaming through EOF remains outside those stage interfaces. The `jasterish`
CLI instead requires a complete regular source file and rejects excess input.

Morphlex accepts at most 65,536 lexer tokens, including whitespace tokens. If
input remains after that capacity is reached, it exits 2 with a diagnostic and
no vector output. An input ending exactly at capacity still succeeds.

Detected read/write errors exit 2 and report the failing operation to stderr
when available. Writes retry interruptions and complete partial transfers;
zero progress is an error. A write failure can leave already-written output,
so callers must check the exit status before accepting a dump.

## Signed commits and pull requests

A commit is signed locally. A pull request then asks GitHub to merge the pushed
feature branch into protected `main`. Creating a pull request does not sign an
old unsigned commit.

For a new change, start from the remote baseline before editing:

```sh
git fetch origin
git switch --no-track -c feature/your-change origin/main
```

After editing, replace `path/to/file` with the actual files you intend to commit:

```sh
make verify
git add -- path/to/file
git diff --cached
git commit -S -m "feat: describe the change" -m "Explain why the change is needed."
git verify-commit HEAD
```

`-S` requests a signature explicitly. Automatic signing can also be enabled by
`git config --global commit.gpgsign true` after configuring a registered signing
key. Signature verification should report a good signature for your identity.

After the applicable portfolio verification guard and fresh Semgrep/Gitleaks
checks pass on the exact committed state, publish the feature branch and open
the pull request:

```sh
git push --set-upstream origin feature/your-change
gh pr create --draft --base main --head feature/your-change
```

The `gh` command prompts for a title and description and prints the PR link.
Check the PR's **Commits** tab for **Verified**, then complete its required checks
and review before merging. Direct pushes to `main` are restricted by the
organization. Keep commit and push as separate operations and preserve the
original record when correcting a previously unsigned commit.
