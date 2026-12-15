"""Build and execute the native stages without relying on checked-in binaries."""

from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parent.parent
STAGES = {
    "morphology": "morphlex_arm64", "raw": "jstar_raw_arm64",
    "parser": "jstar_parse_arm64", "typed": "jstar_typed_arm64",
}


def checked(command, timeout=30):
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True,
                            timeout=timeout, check=False)
    if result.returncode:
        raise RuntimeError(f"Command failed ({result.returncode}): {command}\n{result.stdout}\n{result.stderr}")
    return result.stdout


def build(output):
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise RuntimeError("Native verification requires macOS ARM64; no tests were skipped")
    for tool in ["as", "ld", "xcrun", "rustc", "rustfmt", "clang"]:
        if shutil.which(tool) is None:
            raise RuntimeError(f"Required tool is missing: {tool}")
    sdk = checked(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).strip()
    for name in STAGES.values():
        obj = output / f"{name}.o"
        checked(["as", "-arch", "arm64", "-o", str(obj), str(ROOT / f"{name}.s")])
        checked(["ld", "-arch", "arm64", "-o", str(output / name), str(obj),
                 "-lSystem", "-syslibroot", sdk, "-e", "_main"])
    checked(["clang", "--target=x86_64-linux-gnu", "-c", str(ROOT / "morphlex.s"),
             "-o", str(output / "morphlex_linux.o")])
    oracle = str(ROOT / "test" / "reference" / "oracle.rs")
    checked(["rustfmt", "--edition", "2024", "--check", "--config", "skip_children=true", oracle])
    checked(["rustc", "--edition=2024", "-D", "warnings", oracle,
             "-o", str(output / "reference-oracle")])
    checked(["rustc", "--edition=2024", "--test", "-D", "warnings", oracle,
             "-o", str(output / "reference-tests")])


def execute(command, source, timeout=5, allowed_stderr_prefix=None):
    # The port documents one bounded read. A regular stdin file makes a whole
    # input available even when it exceeds the host pipe's buffering capacity.
    with tempfile.TemporaryFile() as stdin:
        stdin.write(source.encode("utf-8"))
        stdin.seek(0)
        result = subprocess.run(command, stdin=stdin, capture_output=True,
                                text=True, timeout=timeout, check=False)
    if result.returncode != 0:
        raise AssertionError(f"Program exited {result.returncode}: {command}\n{result.stderr}")
    if result.stderr and (allowed_stderr_prefix is None or any(
        not line.startswith(allowed_stderr_prefix) for line in result.stderr.splitlines()
    )):
        raise AssertionError(f"Unexpected stderr from {command}: {result.stderr}")
    return result.stdout


def compare(actual_command, reference_command, source):
    # The upstream parser reports recovered syntax errors on stderr. The port's
    # public dump omits those diagnostics; compare the recovered AST, and still
    # reject unknown diagnostics or any nonzero reference exit.
    expected = execute(reference_command, source, allowed_stderr_prefix="Parse warning: ")
    actual = execute(actual_command, source)
    if actual != expected:
        raise AssertionError(f"Input: {source[:500]!r}\nExpected: {expected[:2500]!r}\nActual: {actual[:2500]!r}")
    return actual
