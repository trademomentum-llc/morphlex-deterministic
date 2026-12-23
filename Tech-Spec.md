# Morphlex verification technical specification

Authority: `Requirements.md`; design: `Design-Spec.md`.

## Toolchain and interfaces

- Runtime target: macOS on ARM64, Apple assembler/linker and macOS SDK.
- Harness: Python 3 standard library and Rust compiler; no package download is
  required during verification.
- Runtime programs read text from stdin and produce deterministic text dumps.
- Reference baseline: `trademomentum-llc/apps` commit
  `0107c79000d59095e45413e7a8161519552d4ed9`, the revision named in the type-checker
  port. Preserve licensing and record checksums and adapter transformations.
- Raw tokenizer dump: seven hexadecimal fields per token. Morphlex dump: five
  hexadecimal fields. Parser/type-checker dumps use the grammars in their source
  headers.
- Reference hashing uses FNV-1a 32-bit to match the port's documented convention;
  it does not claim BLAKE3 compatibility.

## Required checks

`make verify` is the public local check; `make test` runs the same required checks
so the portfolio verification guard discovers and executes them. Verify Python
syntax, build all native stages, compile the reference, validate test identities,
exercise documented outputs and independent comparisons, and test failure paths.
Keep test reports and build output ignored. Fail on unsupported host or missing
tools instead of skipping required native execution.

Fresh Semgrep and Gitleaks scans are additional publication requirements. Their
reports must state coverage limits for assembly and the reference excerpts.
GitHub's configured CodeQL analysis and PR review requirements remain in force.

## Recovery and provenance

Original local commit: `a52f0c3313c866ce306e154a63ebfe5ddb63bf16`.
Remote signed baseline: `0818112d2fb48d4b89c402481d85dd9ec9b55918`.
Create new commits rather than amending or deleting those records. Verify the
new commit signature before push and read back its remote verification status.

## Amendments

### AMEND-001 - Native IR interface and verification (2026-12-15)

The `jstar_ir_arm64.s` source defines `MLX_EMIT_IR` before including the typed
frontend. The conditional hook invokes lowering after in-place type annotation.
The shared implementation is still built and verified independently in typed mode.

IR instruction records are 64 bytes: kind, destination, operator, and type are
eight-byte fields, followed by two (kind, payload) value pairs. A value is an
immediate i64 or a virtual register ID. A dedicated counter bounds the array at
4,096 instructions. No dynamic allocator or new runtime dependency is required.

The deterministic text interface is version 1:

```text
irprogram v=1
function _start ret=03 next=1
block entry
bin dest=0 op=00 ty=01 lhs=i:1 rhs=i:2
return r:0
```

`next` is the next virtual-register ID. IDs and immediate values print decimal;
operators and types print two hex digits. Binary op codes 00..03 are add, sub,
mul, div. Unary lines use `un dest=N op=00 ty=HH src=V` for negation.
Values use `i:N` or `r:N`. A no-op is `nop`. The final line is
`return V`, `return -` (void), or `halt i:0` (no explicit return).

All lines end with LF. The entry function has the upstream default Int return
type (03), regardless of an individual Return annotation. The pinned lowerer
allocates a register for every supported Execute; statement no-ops do not
allocate. It retains the last explicit return even when later instructions
exist. These inherited choices must remain visible in differential tests. Raw
mode does not map the words `modulo`, `not`, or `nop` to instructions; they remain
outside this slice. Stray `end`, `with`, and `to` tokens can produce statement
no-ops through the existing parser.

The added upstream source is `src/jstar/ir.rs` at the already-pinned revision,
blob `3fec5c4b6431e812d7d47df6080114c071ff0571`. Only comment punctuation is
normalized to ASCII. Provenance records its adapted hash and preserves licensing.
Native unsupported constructs exit 2 before a dump; the oracle can describe
broader upstream semantics, but native coverage claims remain limited to this slice.

### AMEND-002 - Machine-code and bootstrap contracts (2026-12-15)

MLX-R13 through MLX-R15 introduce two assembly-hosted machine emitters. Both run
on ARM64 macOS. `jstar_codegen_arm64` emits AArch64 function bytes;
`jstar_codegen_x86_64` emits x86-64 function bytes. Source arrives through the
existing bounded stdin interface. Successful stdout contains only raw binary
code, with no header, text banner, timestamp, or path. Check process status before
accepting output. This is not yet a Mach-O/ELF file or a standalone executable.

The generated function has no arguments and returns an i64 bit pattern in x0
(AArch64) or rax (x86-64 System V). Stack storage is eight bytes per IR register,
rounded up to a multiple of 16. Maximum storage is 32,768 bytes. The first
backends preserve the frame pointer and return address as applicable, use only
caller-saved scratch registers, and restore the entry stack state. Source IR
no-ops become machine no-ops. All machine arithmetic is 64-bit in this slice.
Invalid signed division raises an arithmetic trap rather than returning a
target-dependent value. No system call or external symbol is emitted by the
function body.

The future native CLI and executable packagers must provide explicit target,
entrypoint, ABI, error, and output-file contracts before implementation. ARM64
Mach-O execution and x86-64 ELF/freestanding execution require distinct runtime
adapters. macOS startup currently links against the SDK's System library; the
assembly code uses direct OS interfaces. Independence from a C compiler is not
a claim that the development OS or its system libraries contain no C/C++.

The self-hosting gate will retain the assembly seed identity, Jasterish compiler
source, all stage binaries, exact target/configuration, hashes, and semantic
results. Stage 0 builds stage 1 from the Jasterish compiler source; stage 1 builds
stage 2; stage 2 builds stage 3. Stage 2 and stage 3 must match byte-for-byte for
each supported self-hosting target. These stages do not exist yet.

Instruction references: the [Arm A64 ISA](https://developer.arm.com/documentation/ddi0602/latest/)
and [Intel instruction manuals](https://www.intel.com/content/www/us/en/developer/articles/technical/intel-sdm.html).
Independent assembler output and execution tests, rather than copied opcode
tables in the test harness, establish instruction-encoding evidence.

### AMEND-003 - Executable format contracts (2026-12-15)

`make executables` builds `jstar_macho_arm64` and `jstar_elf_x86_64`. Both are
assembly compiler programs hosted on ARM64/macOS and accept the same stdin
source subset as `jstar_ir_arm64`. Their stdout is a target executable, not a raw
function. Compilation returns 0 on success and 2 on detected errors. Checked
writes can leave partial output after an I/O failure; callers must check status.

The Mach-O contract is little-endian MH_EXECUTE/CPU_TYPE_ARM64 with MH_PIE,
__PAGEZERO at zero through 4 GiB, __TEXT based at 4 GiB, and __LINKEDIT following
the text mapping. Segment offsets and virtual sizes use 16-KiB alignment. Code
starts at file offset 0x4000: a 16-byte call/exit stub precedes the unmodified
function. LC_MAIN identifies the stub. LC_LOAD_DYLINKER names `/usr/lib/dyld`;
LC_LOAD_DYLIB names `/usr/lib/libSystem.B.dylib`. LC_BUILD_VERSION declares macOS
11.0 as the format's deployment baseline; runtime evidence identifies the actual
tested OS. This is not a claim of testing every macOS release.

LC_CODE_SIGNATURE points to a big-endian embedded SuperBlob containing one
CodeDirectory (version 0x20400, SHA-256, 4-KiB hash pages, ad-hoc/linker-signed flags,
identifier `jasterish`, executable-main-binary flag). All bytes before the signature,
including headers and text padding, are covered. All reserved fields and padding
are deterministic zeroes. The linker-signed flag describes the signature form;
no external linker is invoked by the packager.

The ELF contract is little-endian ELFCLASS64, ET_EXEC, EM_X86_64, with program
headers immediately following the 64-byte ELF header. A single RX PT_LOAD maps
the complete file at virtual/physical address 0x400000, with 4-KiB alignment.
PT_GNU_STACK requests RW, without X. No interpreter, relocation, symbol table,
section table, or dynamic dependency is needed for this subset. Entry is 0x401000:
a 32-byte Linux call/exit stub precedes the unchanged function. A different
freestanding startup contract will be specified before kernel/driver claims.

The emitted entrypoints terminate rather than returning to an unknown caller.
Their integer result is available to the parent as status `result & 255`.
Arithmetic traps remain traps. The compiler does not chmod stdout or install
files; the documented caller writes to a file, checks compilation, and sets its
execute permission before running it.

Format references: [Apple Mach-O loader definitions](https://github.com/apple-oss-distributions/xnu/blob/main/EXTERNAL_HEADERS/mach-o/loader.h),
[Apple code signature definitions](https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/kern/cs_blobs.h),
[ELF program loading](https://refspecs.linuxfoundation.org/elf/elf.pdf), and
[QEMU generic loader](https://www.qemu.org/docs/master/system/generic-loader.html).

### AMEND-004 - Jasterish command and filesystem contract (2026-12-15)

`make cli` assembles/links `.build/jasterish` from `jasterish.s` and its shared
assembly includes. Public syntax is:

```text
jasterish build SOURCE --target arm64-macos -o OUTPUT
jasterish build SOURCE --target x86_64-linux -o OUTPUT
jasterish --help
jasterish --version
```

`-h` aliases `--help`; `jasterish build --help` is also supported. Build options
may precede/follow the source. `--` ends option parsing, allowing a dash-prefixed
source path. `-o` and `--target` take separate following arguments; equals forms,
implicit targets, multiple inputs, stdin/stdout pseudo-paths, run subcommands,
and installation are not introduced. A literal `-` is a filename when used as
a path. Version is `jasterish 0.1.0 (assembly bootstrap)`.

The driver runs on ARM64/macOS. Target 1 selects existing Mach-O/ARM64 emission;
target 2 selects existing ELF/x86-64 emission with the Linux exit ABI. Build
success is silent and returns 0. Usage, source, and publication errors return 2
with stderr diagnostics. A generated program's exit status is separate from its
compiler's status. The CLI itself never executes generated instructions.

Input is opened read-only/nonblocking and verified as a regular file with
`fstat64`. Input symlinks to regular files are permitted. The read loop retries
EINTR, accepts short reads, and requires EOF; an extra-byte probe distinguishes
exact 262,144-byte input from oversized input. Empty source remains valid.
Record source device/inode for output-alias checks. Parser recovery and all
existing language semantics remain unchanged.

Output paths must be nonempty, under 1,024 bytes, with a final component other
than `.` or `..` and no trailing slash. Operations use `openat`, `fstatat64`,
`unlinkat`, and `renameat` relative to the opened parent. Existing regular output
may be replaced; symlinks, directories, other nonregular entries, and an entry
with the source device/inode are rejected. Staging names include process ID and
a bounded collision counter. O_CREAT|O_EXCL|O_NOFOLLOW ensures a collision cannot
truncate another file. Creation starts with mode 0600; successful images get 0700.
Write errors/zero progress, chmod, fsync, close, or rename errors abort before
publication and attempt owned-file cleanup. Cleanup failure is separately reported.
Rename commits the output atomically; power-loss durability is not claimed.

Darwin syscall numbers and carry/errno semantics are taken from the existing
native I/O contract and [XNU syscall definitions](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/kern/syscalls.master).
File flags/stat layout follow the macOS SDK headers; the descriptor-based rename
uses the platform's [rename semantics](https://developer.apple.com/library/archive/documentation/System/Conceptual/ManPages_iPhoneOS/man2/rename.2.html).
All frontend, raw-codegen, and standalone packager contracts remain unchanged.

### AMEND-005 - IR v2 local memory contract (2026-12-15)

Declarations are `TYPE name [COUNT]`, or `array COUNT name` for long elements.
COUNT defaults to 1 and must be positive. Types boolean/bool/flag, byte, short,
integer/int and existing integer aliases, long, and char/character/letter have
widths 1, 1, 2, 4, 8, and 2 respectively. Float, double, void, global, and self
storage are rejected. Names use the existing frontend's lowercase normalization;
duplicate declarations (including case variants) and use before declaration fail.
A multi-element buffer requires explicit load/indexing when used as a value.

```text
integer counter
store 42 into counter
byte buffer 4
store counter into buffer at 1
load from buffer at 1
long pointer
addressof buffer
store it into pointer
store byte 255 through pointer at 2
load byte through pointer at 2
return it
```

Named forms are `load NAME` / `load from NAME`, `store VALUE into NAME`, and
`addressof NAME`, each optionally followed by `at INDEX` (default zero). Indirect
forms are `load TYPE through POINTER` and `store TYPE VALUE through POINTER`,
optionally followed by `at INDEX`. Indirect TYPE must be the literal canonical
name boolean, byte, short, integer, long, or char. Values/indices/pointers may be
integer literals, scalar variables, or `it`/`that`; addressed/nested expressions
and extra operands are rejected. Arithmetic retains its prior arity/default rules.
The indirect type marker is syntax, even if a variable has the same name.

Named literal indices must satisfy 0 <= index < count at compile time; variable
indices get unsigned runtime checks. Indirect indices are nonnegative, scaled
by width with checked pointer addition, and the entire access must fit within
[arena, arena + logical_bytes). Invalid indirect accesses trap (ARM64 BRK,
x86-64 UD2). Unaligned indirect accesses are permitted. Boolean loads and stores
normalize nonzero to 1. Signed narrow loads sign-extend; stores retain low bits.
Address-of produces a native address; it may identify any valid element but not
one-past-end. These addresses cannot be used after the function returns.

The table holds at most 256 objects and 65,536 logical bytes, with each object
aligned to its element width. All declarations and implicit scalar loads count
against the existing 4,096 IR-record limit. Vreg spills occupy align16(next*8)
bytes, followed by align16(logical_bytes) bytes of zeroed local storage. All
layout calculations are checked before emission; the largest frame is 98,304
bytes. The compile input/output limits and CLI atomic publication contract hold.

Memory programs dump `irprogram v=2`, with `locals=N memory=B` after the existing
function header. Records remain 64 bytes: kind 0/1/2 retain bin/un/nop. Kind 3
is local (object ID at +8). Kinds 4/6 are named load/address (dest +8, object +16,
type +24, index kind/payload +32/+40). Kind 5 is store (object +8, type +24,
index +32/+40, value +48/+56). Kind 7 is pointer load (dest +8, type +24,
pointer +32/+40, index +48/+56). Kind 8 is pointer store (value +8/+16,
type +24, pointer +32/+40, index +48/+56). Value pairs retain i:/r: semantics.
The 64-byte local table stores name pointer/length, type, count, byte offset,
and byte length at +0/+8/+16/+24/+32/+40. Arrays use type long in this table.
Local dumps expose ID, type, count, and offset, not process addresses or names.

Frontend compatibility: newlines remain whitespace and bare nouns retain implicit
integer declaration syntax. After arithmetic, `end` separates a following
declaration from the arithmetic operand list. Memory validation applies to the
materialized typed AST; earlier parser recovery behavior is unchanged. An
indirect-only program with no declarations still uses IR v2 (locals=0 memory=0)
and traps on access. Neither this profile nor its tests claim strict parsing of
all malformed raw source.

The indirect bounds rule applies to the effective access, not the original base
pointer. For example, subtracting one element width from an arena address and
using index 1 accesses that original element. Indices must be nonnegative signed
64-bit values; both index-times-width and pointer-plus-offset must fit unsigned
64 bits without wrapping. The complete effective access must then fit inside
the arena. A width larger than the whole arena always traps.

### AMEND-006 - Structured IR v3 and function ABI (2026-12-15)

`return VALUE` immediately exits the current invocation; `return` and implicit
fallthrough return zero. Top-level return ends the program. This explicitly
supersedes earlier deferred/last-return selection. Unsupported/unresolved source
is still rejected even if it is statically unreachable after a return.

Comparisons `compare`, `equal`, `less`, and `greater` take exactly two value
operands and yield boolean 0/1. `compare` preserves the upstream not-equal meaning;
less/greater use signed 64-bit ordering. Arithmetic keeps wrapping/division rules.
`if CONDITION ... else ... end` and `while CONDITION ... end` use one result-producing
operation as their condition. Missing/non-value conditions and while-else are
rejected. Nonzero means true. The parser's `for NAME from START to LIMIT ... end`
remains its existing exclusive-upper-bound, increment-by-one desugaring. Sequence
regions are supported; a standalone else/branch region is rejected.

Every executed arithmetic, comparison, explicit load, address-of, or call updates
`it`/`that`. Conditions also update it, including a final false loop condition.
Stores, declarations, implicit variable loads, and returns do not update it.
Each invocation begins with zero. Locals retain function-wide, naturally aligned,
zero-at-entry storage and sequential lexical name resolution; declarations in a
branch are allocated at entry and are not reinitialized on each loop iteration.
Duplicate names in the same function remain errors, including repeated for-loop
induction declarations. Different functions may use the same local names.

Functions use `define NAME with TYPE PARAM [with TYPE PARAM] ... end`, or omit
`with` for no parameters. `call NAME ARG...` requires the exact parameter count.
Definitions are top-level only; `_start` is reserved. Calls may precede definitions.
Supported parameter types are the six scalar storage types from AMEND-005;
parameters consume ordinary local slots and truncate/normalize on entry.
`argument N` accesses the unmodified incoming 64-bit argument, even if its named
parameter is later changed. Argument indices must be literal valid zero-based
indices. Function return values are always 64-bit, regardless of the historical
frontend's placeholder function-return annotation. Foreign calls, variadics,
closures, function addresses, and caller-buffer dereferences are not introduced.

There are at most 64 functions including `_start`, six parameters per function,
64 nested structural regions, 64 active invocations including `_start`, 4,096 IR
records per program, 256 local objects per program (parameters included), 65,536
local bytes per function, and 4,094 temporaries per IR v3 function. Exceeding a
compile-time limit fails with exit 2/no output; a 65th active invocation traps
with BRK/UD2. Loops have no artificial runtime iteration limit. Tests use bounded
subprocess execution. Pointer checks remain against the current invocation's own
local arena; passing a pointer does not authorize dereferencing another frame.

IR v3 begins with `irprogram v=3`. Functions are ordered entry first, then source
order, with headers `function id=F name=NAME args=A next=V locals=L memory=B` and
`block entry`. Each record line begins `n=N `, where N is its program-global
record index. Kinds 0..8 retain AMEND-005 layouts. Kind 9 is comparison (dest +8,
comparison 0=ne/1=eq/2=lt/3=gt at +16, boolean type +24, value pairs +32/+48).
Kind 10 branches on zero (target record +8, condition pair +32); kind 11 jumps
(target +8); kind 12 returns (value pair +32); kind 13 calls (dest +8, function ID
+16, argument count +24, argument-table row +32); kind 15 assigns the implicit
result (value pair +32). Call rows hold six 16-byte value pairs. `a:0` denotes the
current implicit result. Every function ends with an implicit zero-return record.
All explicit returns, including unreachable ones, remain in the validated IR.

IR v3 frames reserve [SP+0] for the accumulator and [SP+8] for call depth; temporary
r:N uses [SP+16+8*N]. The local arena follows align16(16+8*V) bytes of spills.
Original incoming arguments occupy temporaries 0..A-1. ARM64 uses x0..x5 for
arguments, x0 for result, x8 for hidden depth; x86-64 uses RDI/RSI/RDX/RCX/R8/R9,
RAX for result, R10 for depth. Entry initializes depth to zero; calls pass depth+1.
All frames preserve 16-byte call alignment and callee-saved registers. These are
internal calls, not a complete public foreign-function ABI.

IR v1/v2 byte layouts are retained when structured execution is unnecessary.
Newline/parameter parsing and recovery remain frontend behavior: declare locals
before arithmetic, and start a parameterized function body with an operation or
control statement so following type/name tokens are not consumed as parameters.
Use explicit `end` delimiters for regions; this stage does not claim a strict
raw-source parser.

For parameterized functions whose body begins with declarations, a local-scope
prefix separates it from the parameter list: `define sum with long limit a long
total ... end`. The existing for-loop parser accepts literal bounds and declares
a signed 32-bit induction variable. Wider counters should use an explicit long
local and a while loop; this amendment does not widen the pinned desugaring.
