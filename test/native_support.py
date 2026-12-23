"""Build and execute the native stages without relying on checked-in binaries."""

from pathlib import Path
import hashlib
import platform
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parent.parent
STAGES = {
    "morphology": "morphlex_arm64", "raw": "jstar_raw_arm64",
    "parser": "jstar_parse_arm64", "typed": "jstar_typed_arm64",
    "ir": "jstar_ir_arm64",
    "code_arm64": "jstar_codegen_arm64",
    "code_x86_64": "jstar_codegen_x86_64",
    "macho": "jstar_macho_arm64",
    "elf": "jstar_elf_x86_64",
}


def checked(command, timeout=30):
    result = subprocess.run(command, cwd=ROOT, capture_output=True, text=True,
                            timeout=timeout, check=False)
    if result.returncode:
        raise RuntimeError(f"Command failed ({result.returncode}): {command}\n{result.stdout}\n{result.stderr}")
    return result.stdout


def toolchain_identity():
    """Retain the actual build tools and host/SDK used by this verification run."""
    tools = {}
    for name, arguments in [("as", ["--version"]), ("ld", ["-v"]),
                            ("clang", ["--version"]), ("rustc", ["-vV"]),
                            ("rustfmt", ["--version"])]:
        found = shutil.which(name)
        if found is None:
            raise RuntimeError(f"Required tool is missing: {name}")
        path = Path(found).resolve()
        # Preserve argv[0] for multicall launchers such as rustup proxies.
        result = subprocess.run([found, *arguments], capture_output=True,
                                text=True, timeout=10, check=True)
        tools[name] = {"invocation_path": found, "path": str(path),
                       "version": (result.stdout + result.stderr).strip(),
                       "sha256": hashlib.sha256(path.read_bytes()).hexdigest()}
    return {"host": {"system": platform.system(), "machine": platform.machine(),
                     "release": platform.release(), "macos": platform.mac_ver()[0]},
            "sdk": {"path": checked(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).strip(),
                    "version": checked(["xcrun", "--sdk", "macosx", "--show-sdk-version"]).strip()},
            "python": {"path": str(Path(sys.executable).resolve()), "version": sys.version},
            "tools": tools}


def build(output):
    if platform.system() != "Darwin" or platform.machine() != "arm64":
        raise RuntimeError("Native verification requires macOS ARM64; no tests were skipped")
    for tool in ["as", "ld", "xcrun", "rustc", "rustfmt", "clang"]:
        if shutil.which(tool) is None:
            raise RuntimeError(f"Required tool is missing: {tool}")
    sdk = checked(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).strip()
    # STAGES retain their stdin/stdout contract. The file-oriented CLI has its
    # own argument and descriptor tests, but shares the same native build gate.
    for name in (*STAGES.values(), "jasterish"):
        obj = output / f"{name}.o"
        checked(["as", "-arch", "arm64", "-o", str(obj), str(ROOT / f"{name}.s")])
        checked(["ld", "-arch", "arm64", "-o", str(output / name), str(obj),
                 "-lSystem", "-syslibroot", sdk, "-e", "_main"])
    checked(["clang", "--target=x86_64-linux-gnu", "-c", str(ROOT / "morphlex.s"),
             "-o", str(output / "morphlex_linux.o")])
    build_io_probes(output, sdk)
    checked(["as", "-arch", "arm64", "-o", str(output / "sha256_probe.o"),
             str(ROOT / "test/sha256_probe.s")])
    checked(["ld", "-arch", "arm64", "-o", str(output / "sha256_probe"),
             str(output / "sha256_probe.o"), "-lSystem", "-syslibroot", sdk, "-e", "_main"])
    oracle = str(ROOT / "test" / "reference" / "oracle.rs")
    checked(["rustfmt", "--edition", "2024", "--check", "--config", "skip_children=true", oracle])
    checked(["rustc", "--edition=2024", "-D", "warnings", oracle,
             "-o", str(output / "reference-oracle")])
    checked(["rustc", "--edition=2024", "--test", "-D", "warnings", oracle,
             "-o", str(output / "reference-tests")])


def build_io_probes(output, sdk):
    # Each row is (syscall, buffer offset, requested bytes, result, error carry).
    # These are syscall contracts, not recorded outputs from the implementation.
    scenarios = {
        "read_interrupt": (1, 8, 3, [(3, 0, 8, 4, 1), (3, 0, 8, 3, 0)]),
        "read_eof": (1, 8, 0, [(3, 0, 8, 4, 1), (3, 0, 8, 0, 0)]),
        "read_error": (1, 8, 0, [(3, 0, 8, 4, 1), (3, 0, 8, 9, 1)]),
        "write_interrupt_partial": (0, 6, 6, [
            (4, 0, 6, 4, 1), (4, 0, 6, 2, 0), (4, 2, 4, 4, 1),
            (4, 2, 4, 1, 0), (4, 3, 3, 3, 0),
        ]),
        "write_zero": (0, 6, 0, [(4, 0, 6, 0, 0)]),
        "write_partial_error": (0, 6, 0, [(4, 0, 6, 2, 0), (4, 2, 4, 9, 1)]),
        "write_empty": (0, 0, 0, []),
    }
    helper = (ROOT / "native_io.inc").read_text()
    syscall = "    svc #0x80"
    if helper.count(syscall) != 4:
        raise RuntimeError("I/O probe must account for every shared helper syscall")
    helper = helper.replace(syscall, "    bl mlx_test_syscall")
    driver = (ROOT / "test/io_probe.s").read_text()
    for name, (is_read, length, result, steps) in scenarios.items():
        definitions = (f".equ MLX_PROBE_READ, {is_read}\n"
                       f".equ MLX_PROBE_LENGTH, {length}\n"
                       f".equ MLX_PROBE_RESULT, {result}\n")
        table = ".section __DATA,__data\n.align 3\nmlx_test_steps:\n"
        table += "".join("    .quad " + ", ".join(map(str, step)) + "\n" for step in steps)
        table += "mlx_test_steps_end:\n"
        source = output / f"io-{name}.s"
        source.write_text(definitions + driver + "\n" + helper + "\n" + table)
        obj = source.with_suffix(".o")
        checked(["as", "-arch", "arm64", "-o", str(obj), str(source)])
        checked(["ld", "-arch", "arm64", "-o", str(output / f"io-{name}"), str(obj),
                 "-lSystem", "-syslibroot", sdk, "-e", "_main"])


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
