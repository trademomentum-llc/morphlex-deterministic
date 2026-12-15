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
diagnostic line starts with its known `Parse warning: ` prefix. Native programs
must emit no stderr. Nonzero exits and timeouts always fail. AST output is still
compared exactly; the reference's warning text is not an expected assembly dump.

`oracle.rs` compiles as a reference executable and with `rustc --test`, retaining
55 upstream unit tests. The native harness performs additional differential
comparisons and independent golden checks. Expected native behavior is never
recorded by treating the assembly output as an oracle.

The implementation documents a bounded single read from stdin. Differential
tests use a regular stdin file so the full bounded input is available, including
stress cases larger than a pipe buffer. This does not claim streaming input or
Unicode parity beyond the port's existing supported behavior.
