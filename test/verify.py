#!/usr/bin/env python3
"""Build and verify the standalone ARM64 compiler and verification regressions."""

import argparse
from datetime import datetime, timezone
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parent.parent


def fingerprints():
    result = {}
    for root, directories, files in os.walk(ROOT):
        directories[:] = [name for name in directories if name not in
                          {".git", ".build", "test-reports", "__pycache__"}]
        for name in files:
            path = Path(root) / name
            if path.suffix in {".s", ".inc", ".rs", ".jstr", ".py", ".md", ".json", ".sh"} or name in {
                "Makefile", ".gitignore", ".semgrepignore", "LICENSE",
            }:
                result[str(path.relative_to(ROOT))] = hashlib.sha256(path.read_bytes()).hexdigest()
    return dict(sorted(result.items()))


def source_checks(validate_source, native):
    for path in sorted((ROOT / "test").glob("*.py")):
        validate_source(path.read_text(), str(path))
    for path in sorted((ROOT / "aetherProbe").glob("*.sh")):
        native.checked(["bash", "-n", str(path)])


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--list", action="store_true", help="List stable test identities without running tests")
    parser.add_argument("--case", action="append", help="Run a selected case for development; not a full verification")
    args = parser.parse_args(argv)
    report_dir = ROOT / "test-reports"
    report_dir.mkdir(exist_ok=True)
    report = {"timestamp": datetime.now(timezone.utc).isoformat(), "status": "fail",
              "full_suite": not bool(args.case)}
    try:
        before = fingerprints()
        report["fingerprints"] = [{"path": path, "sha256": digest}
                                  for path, digest in before.items()]
        from case_catalog import catalog, enumerate_cases, validate_source
        import native_support as native
        import test_native
        import codegen_support as codegen
        import test_codegen
        import package_support as packaging
        import test_package
        import cli_support as cli
        import test_cli
        import test_memory
        import test_flow

        source_checks(validate_source, native)
        suite = unittest.TestSuite(unittest.defaultTestLoader.loadTestsFromTestCase(cls)
                                   for cls in (*test_native.CLASSES, test_codegen.Codegen,
                                               test_package.Packaging, test_cli.CompilerCLI,
                                               test_memory.Memory, test_flow.ControlFlow))
        rows = catalog(suite)
        (report_dir / "cases.json").write_text(json.dumps(rows, indent=2) + "\n")
        if args.list:
            print(json.dumps(rows, indent=2))
            return 0
        if args.case:
            unknown = set(args.case) - {row["id"] for row in rows}
            if unknown:
                parser.error(f"Unknown case IDs: {sorted(unknown)}")
            suite = unittest.TestSuite(test for test in enumerate_cases(suite)
                                       if getattr(test, test._testMethodName).case_id in args.case)
        report["cases"] = catalog(suite)
        with tempfile.TemporaryDirectory(prefix="morphlex-verify-") as directory:
            test_native.NativeStages.output = Path(directory)
            test_codegen.Codegen.output = Path(directory)
            test_package.Packaging.output = Path(directory)
            test_cli.CompilerCLI.output = Path(directory)
            test_memory.Memory.output = Path(directory)
            test_flow.ControlFlow.output = Path(directory)
            report["toolchain"] = native.toolchain_identity()
            native.build(Path(directory))
            report["execution_environment"] = codegen.prepare(Path(directory))
            packaging.prepare(Path(directory))
            cli.prepare(Path(directory))
            result = unittest.TextTestRunner(verbosity=2).run(suite)
        report.update({"tests_run": result.testsRun, "failures": len(result.failures),
                       "errors": len(result.errors), "skipped": len(result.skipped),
                       "comparisons": test_native.NativeStages.comparisons,
                       "codegen_byte_comparisons": test_codegen.Codegen.comparisons,
                       "codegen_executions": test_codegen.Codegen.executions,
                       "packaging_comparisons": test_package.Packaging.comparisons,
                       "packaging_executions": test_package.Packaging.executions,
                       "sha256_vectors": test_package.Packaging.hash_vectors,
                       "flow_ir_comparisons": test_flow.ControlFlow.ir_comparisons,
                       "flow_byte_comparisons": test_flow.ControlFlow.comparisons,
                       "flow_executions": test_flow.ControlFlow.executions,
                       "flow_cli_executions": test_flow.ControlFlow.cli_executions,
                       "memory_ir_comparisons": test_memory.Memory.ir_comparisons,
                       "memory_byte_comparisons": test_memory.Memory.comparisons,
                       "memory_executions": test_memory.Memory.executions,
                       "memory_cli_executions": test_memory.Memory.cli_executions,
                       "cli_comparisons": test_cli.CompilerCLI.comparisons,
                       "cli_executions": test_cli.CompilerCLI.executions,
                       "details": [(test.id(), error) for test, error in result.failures + result.errors]})
        after = fingerprints()
        report["fingerprints_unchanged"] = before == after
        passed = (result.wasSuccessful() and result.testsRun > 0
                  and not result.skipped and before == after)
        report["status"] = "pass" if passed else "fail"
    except (OSError, RuntimeError, ValueError, SyntaxError, ImportError, subprocess.SubprocessError) as error:
        report["setup_error"] = str(error)
        print(f"Verification setup failed: {error}", file=sys.stderr)
        passed = False
    (report_dir / "native.json").write_text(json.dumps(report, indent=2) + "\n")
    print(f"Verification: {report['status']}; evidence: {report_dir / 'native.json'}")
    return 0 if passed else 1


if __name__ == "__main__":
    raise SystemExit(main())
