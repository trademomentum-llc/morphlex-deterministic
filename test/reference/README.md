# Independent compiler reference

The reference is derived from the Rust implementation in
`trademomentum-llc/apps` at commit
`0107c79000d59095e45413e7a8161519552d4ed9`. This is the revision cited by the
existing `jstar_typed_arm64.s` port. The local lexer, morphology, semantics, and
JStar module excerpts matched that upstream revision before comment punctuation
was normalized to ASCII for repository policy.
`PROVENANCE.json` records the source blobs, local SHA-256 hashes, and adaptations.
The upstream license is retained in `LICENSE`.

The standalone reference preserves the upstream tokenizer, phrase builder,
semantic analyzer, parser, and type checker algorithms. Changes for this test
adapter are limited to:

- Replace BLAKE3 with FNV-1a 32-bit, matching the assembly port's documented hash
  convention in both token identity and keyword lookup.
- Remove serialization derives and supply standard-library error traits so the
  oracle compiles offline without the full application's dependencies.
- Extract only the tokenizer functions from the larger JStar module.
- Use ASCII punctuation in adapted source comments.
- Serialize upstream AST values according to the dump grammars in the assembly
  source headers. Untyped array declarations print `ty=09` and a separate size;
  typed arrays print `ty=09[size]`.

Recovered parser warnings from the Rust reference are permitted only when each
diagnostic line starts with its known `Parse warning: ` prefix. Successful native
comparisons must emit no stderr. Nonzero exits and timeouts always fail. AST output is still
compared exactly; the reference's warning text is not an expected assembly dump.

`oracle.rs` compiles as a reference executable and with `rustc --test`, retaining
65 upstream unit tests (55 frontend and 10 IR). The native harness performs additional differential
comparisons and independent golden checks. Expected native behavior is never
recorded by treating the assembly output as an oracle.

The implementation documents a bounded single read from stdin. Differential
tests use a regular stdin file so the full bounded input is available, including
stress cases larger than a pipe buffer. This does not claim streaming input or
Unicode parity beyond the port's existing supported behavior.

Failure regressions separately assert exit 2, diagnostic text, and output state
for capacity exhaustion and closed descriptors. The test-only `io_probe.s`
driver exercises the shared `native_io.inc` body with SVC sites redirected to
a deterministic syscall stand-in; production executables retain real syscalls.
The stand-in asserts arguments against explicit Darwin syscall contracts and
uses real reads/writes for successful transfers. It injects EINTR, short writes,
EOF, zero progress, and permanent errors without timing-dependent signals.
This tests helper retry logic, not OS signal delivery; closed-descriptor cases
provide the end-to-end error checks on the nine standalone stage executables.
The unified CLI has separate descriptor, complete-file-read, and publication
tests because its public interface takes file paths rather than stdin/stdout.

The IR source is pinned to the same commit as the frontend, with only comment
punctuation normalized to ASCII. The `ir` oracle mode runs the upstream lowerer
after raw parsing/type checking and serializes its straight-line subset according
to Tech-Spec.md AMEND-001. It rejects other IR shapes instead of silently omitting
them. Upstream unit tests cover broader IR features that the new native slice
does not yet implement; those tests are not native coverage claims.

Machine-function and executable tests use this independent IR lowerer together
with a separate arithmetic evaluator and Apple's assembler. Executable format
checks parse the emitted structures; they are not snapshots of compiler output.
Python `hashlib` and published SHA-256 vectors validate the production assembly
hash routine. Apple's signature verifier and macOS loader independently check
the Mach-O files. QEMU's ELF loader loads the complete ELF image; an assembly
fixture supplies only the Linux exit syscall, so this is not Linux-kernel
execution evidence. None of these development oracles participate when the
assembly compiler compiles a Jasterish source program.

## Bounded local-memory oracle

AMEND-005 intentionally differs from the old upstream memory IR.
`test/memory_support.py` consumes the pinned Rust **typed AST**, resolves the
new local-memory contract independently, models storage with a Python bytearray,
and produces symbolic assembly for the system assembler. It never obtains
expected records, results, or instruction bytes from the native implementation.
Existing arithmetic-only tests continue using the upstream IR oracle unchanged.

## Structured-execution oracle

AMEND-006 selects immediate returns everywhere. Programs requiring branches,
calls, comparisons, function bodies, or early return use `test/flow_support.py`.
Its AST interpreter executes syntax recursively, independently of the separately
lowered IR and symbolic assembler expectations. `memory_support.py` supplies
shared typed-dump parsing and memory instruction expectations. Programs with
unchanged straight-line tail-return behavior retain the pinned upstream IR oracle.
No pinned Rust source or provenance hash is changed. The earlier stable case IDs
remain; their last-return-wins expectations are updated to the user's explicitly
chosen immediate-return contract.

The QEMU fixture now maps 16 MiB and places its stack at 15 MiB, separated from
raw code at 1 MiB and ELF text at 4 MiB. This permits the verified 64-invocation
limit with large local frames. The fixture remains isolated and supplies only
the documented exit ABI for ELF tests.
