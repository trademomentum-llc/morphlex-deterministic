"""Real CLI invocation and deterministic syscall fault builds."""

from pathlib import Path
import subprocess

import native_support as native

TARGETS = {"arm64-macos": "macho", "x86_64-linux": "elf"}
FAULTS = {
    "read_interrupt_short": 1, "read_error": 2,
    "write_interrupt_short": 3, "write_zero": 4, "write_partial_error": 5,
    "chmod_error": 6, "fsync_error": 7, "close_error": 8, "rename_error": 9,
    "create_error": 10, "collisions": 11, "cleanup_error": 12,
    "stat_output_error": 13, "stage_matches_output": 14,
    "source_close_error": 15, "source_stat_error": 16,
    "eof_probe_error": 17, "stage_exhausted": 18,
}


def run(output, directory, arguments, name="jasterish", **kwargs):
    return subprocess.run([str(output / name), *map(str, arguments)], cwd=directory,
                          capture_output=True, timeout=10, **kwargs)


def build(output, directory, source, destination, target="arm64-macos", **kwargs):
    return run(output, directory, ["build", source, "--target", target, "-o", destination], **kwargs)


def prepare(output):
    driver = (native.ROOT / "jasterish_cli.inc").read_text()
    boundary = "cli_syscall:\n    svc #0x80\n    ret"
    if driver.count(boundary) != 1:
        raise RuntimeError("CLI probe must replace exactly one production syscall boundary")
    driver = driver.replace(boundary, "cli_syscall:\n    b cli_fault_syscall")
    entry = (native.ROOT / "jasterish.s").read_text()
    include = '.include "jasterish_cli.inc"'
    if entry.count(include) != 1:
        raise RuntimeError("CLI driver include is missing or ambiguous")
    entry = entry.replace(include, driver)
    fault = (native.ROOT / "test/cli_faults.inc").read_text()
    sdk = native.checked(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).strip()
    for name, number in FAULTS.items():
        path = output / f"cli-{name}.s"
        path.write_text(f".equ CLI_FAULT_KIND, {number}\n" + entry + "\n" + fault)
        obj = path.with_suffix(".o")
        native.checked(["as", "-arch", "arm64", "-o", str(obj), str(path)])
        native.checked(["ld", "-arch", "arm64", "-o", str(path.with_suffix("")), str(obj),
                        "-lSystem", "-syslibroot", sdk, "-e", "_main"])
