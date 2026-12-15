#!/usr/bin/env python3
"""Run the external AetherOS kernel suite; native Morphlex uses make verify."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import time
from datetime import datetime, timezone

PROJECT_ROOT = Path(__file__).resolve().parent.parent
EXTERNAL_ROOT = PROJECT_ROOT.parent
CATEGORIES = {
    "unit": 17, "load": 3, "stress": 4, "ux": 5,
    "usability": 4, "regression": 5, "nonfunctional": 8,
}


def build_test_kernel(kernel_dir, timeout=300):
    """Require a real external build and its output, never a simulated success."""
    if not (kernel_dir / "Makefile").is_file():
        print(f"[BUILD] Missing external kernel Makefile: {kernel_dir}")
        return False
    try:
        result = subprocess.run(
            ["make", "aetheros-test.bin"], cwd=kernel_dir, timeout=timeout,
            capture_output=True, text=True, check=False,
        )
    except (OSError, subprocess.TimeoutExpired) as error:
        print(f"[BUILD] {error}")
        return False
    print(result.stdout, end="")
    print(result.stderr, end="", file=sys.stderr)
    return result.returncode == 0 and (kernel_dir / "aetheros-test.bin").is_file()


def run_emulator(emulator, emulator_dir, kernel, timeout=300):
    launch_script = emulator_dir / "scripts" / "launch.sh"
    if not kernel.is_file() or not launch_script.is_file():
        return "", "External kernel or emulator launcher is missing", 127
    env = dict(os.environ)
    env["KERNEL"] = str(kernel.resolve())
    try:
        result = subprocess.run(
            [str(launch_script), emulator, "ci"], cwd=launch_script.parent,
            env=env, capture_output=True, text=True, timeout=timeout, check=False,
        )
        return result.stdout, result.stderr, result.returncode
    except subprocess.TimeoutExpired:
        return "", "Emulator timed out", 124
    except OSError as error:
        return "", str(error), 127


def parse_results(stdout):
    """Parse serial output and reject missing, duplicate, or inconsistent results."""
    results = {"total": 0, "passed": 0, "failed": 0, "skipped": 0,
               "tests": [], "errors": []}
    blocks = re.finditer(
        r"\[TEST\]\s+Running:\s*(.*?)(?=\[TEST\]\s+(?:Running:|Summary:)|\Z)",
        stdout, re.DOTALL,
    )
    names = set()
    for block in blocks:
        text = block.group(1)
        # test_main.jstr declares lowercase identifier names. Read that header
        # independently: test diagnostics may contain PASS/FAIL words themselves.
        identity = re.match(r"[a-z][a-z0-9_]*", text)
        if identity is None:
            results["errors"].append("Missing test name")
            continue
        name = identity.group()
        statuses = list(re.finditer(
            r"^[ \t]*(?:\u23ed[ \t]*)?\[?(PASS|FAIL|SKIP)\]?(?=[ \t]*(?:\(|$))",
            text[identity.end():], re.MULTILINE,
        ))
        if len(statuses) != 1:
            results["errors"].append("Test must have exactly one completion status")
            continue
        if name in names:
            results["errors"].append("Duplicate test name")
        names.add(name)
        value = statuses[0].group(1)
        results["tests"].append({"name": name, "status": value})
        results["total"] += 1
        results[{"PASS": "passed", "FAIL": "failed", "SKIP": "skipped"}[value]] += 1
    if results["total"] == 0:
        results["errors"].append("No completed tests")
    for label, key in [("Total", "total"), ("Passed", "passed"),
                       ("Failed", "failed"), ("Skipped", "skipped")]:
        matches = re.findall(rf"\[TEST\]\s+{label}:\s*(\d+)", stdout)
        if len(matches) != 1 or int(matches[0]) != results[key]:
            results["errors"].append(f"Missing or inconsistent {label} summary")
    return results


def generate_report(results, emulator, duration, report_path):
    report = {
        "project": "AetherOS", "emulator": emulator,
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "duration_seconds": duration, "results": results,
    }
    report_path.parent.mkdir(parents=True, exist_ok=True)
    report_path.write_text(json.dumps(report, indent=2) + "\n")
    passed = (results["total"] > 0 and results["failed"] == 0
              and results["skipped"] == 0 and not results["errors"])
    print(f"[RESULT] {'PASS' if passed else 'FAIL'}: {results['passed']}/{results['total']} tests")
    for error in results["errors"]:
        print(f"[ERROR] {error}")
    return 0 if passed else 1


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--emulator", choices=["qemu", "bochs", "tinyemu"], default="qemu")
    parser.add_argument("--category", choices=["all"], default="all",
                        help="The external test_main entry point runs the complete suite")
    parser.add_argument("--timeout", type=int, default=300)
    parser.add_argument("--no-build", action="store_true", help="Use an existing real kernel image")
    parser.add_argument("--aetheros-root", type=Path, default=EXTERNAL_ROOT)
    parser.add_argument("--report", type=Path,
                        default=PROJECT_ROOT / "test-reports" / "aetheros.json")
    args = parser.parse_args(argv)
    if args.timeout <= 0:
        parser.error("--timeout must be positive")
    start = time.monotonic()
    external_root = args.aetheros_root.expanduser().resolve()
    kernel_dir = external_root / "jasterish-microkernel"
    kernel = kernel_dir / "aetheros-test.bin"
    if not args.no_build and not build_test_kernel(kernel_dir, args.timeout):
        return 1
    stdout, stderr, code = run_emulator(
        args.emulator, external_root / "emulators", kernel, args.timeout,
    )
    if code != 0:
        print(f"[RUN] Emulator failed with exit {code}: {stderr}", file=sys.stderr)
        return 1
    results = parse_results(stdout)
    expected = sum(CATEGORIES.values())
    if results["total"] != expected:
        results["errors"].append(f"Expected {expected} kernel tests, got {results['total']}")
    return generate_report(results, args.emulator, time.monotonic() - start, args.report)


if __name__ == "__main__":
    sys.exit(main())
