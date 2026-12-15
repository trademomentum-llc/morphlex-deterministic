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
