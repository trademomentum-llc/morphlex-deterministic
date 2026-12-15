# Morphlex deterministic compiler stages

This checkout contains the macOS ARM64 Morphlex vectorizer and JStar raw
tokenizer, parser, and type checker. See `PIPELINE.md` for the complete compiler
design and the three specification files for the current supported scope.

## Verify the changes

On an Apple Silicon Mac with Xcode Command Line Tools, Python 3, and a Rust
compiler supporting the 2024 edition:

```sh
make verify
```

This rebuilds all four ARM64 programs, assembles the earlier Linux x86-64 source,
compiles the independent reference, runs its 55 original unit tests, and checks
the native programs against it. It also checks documented golden outputs,
numeric boundaries, strings, comments, control flow, malformed input, nested and
long inputs, and test-runner failure handling. No packages are downloaded.

The harness writes `test-reports/native.json` and the generated case catalog
`test-reports/cases.json`. Build outputs and reports are ignored by Git. The
Linux variant receives an assembly check, not a Linux runtime claim.

`test/run_tests.py` is the separate AetherOS integration runner. It requires a
real `jasterish-microkernel` and `emulators` installation. Its CLI and reporting
are regression-tested with explicit fixtures; those checks do not boot a kernel.
Use `python3 test/run_tests.py --help` for its external-root option.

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
