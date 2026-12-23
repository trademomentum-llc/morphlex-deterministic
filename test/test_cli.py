"""CLI behavior, standalone target execution, and filesystem transaction tests."""

from concurrent.futures import ThreadPoolExecutor
import os
from pathlib import Path
import shutil
import stat
import subprocess
import tempfile
import unittest

from case_catalog import case
import cli_support as cli
import codegen_support as cg
import native_support as native
import package_support as pkg


class CompilerCLI(unittest.TestCase):
    output = None
    comparisons = 0
    executions = 0

    def check_program(self, directory, source, target, expected=None, name="jasterish"):
        src = directory / "source.jstr"
        dest = directory / "program"
        src.write_text(source)
        ran = cli.build(self.output, directory, src, dest, target, name=name,
                        env={"PATH": "/nonexistent"})
        self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (0, b"", b""))
        self.assertEqual(stat.S_IMODE(dest.stat().st_mode), 0o700)
        self.assertEqual(src.read_text(), source)
        self.assertEqual(list(directory.glob(".jasterish-*.tmp")), [])
        data = dest.read_bytes()
        package = cli.TARGETS[target]
        standalone = pkg.emit(self.output, package, source)
        self.assertEqual((standalone.returncode, standalone.stderr), (0, b""))
        self.assertEqual(data, standalone.stdout)
        ir = cg.reference_ir(self.output, source)
        value = cg.arithmetic_result(ir) & 255
        if expected is not None:
            self.assertEqual(value, expected & 255)
        body = cg.assemble(directory, pkg.TARGETS[package],
                           cg.assembly_oracle(pkg.TARGETS[package], ir))
        startup = (self.output / (package + "-startup.bin")).read_bytes()
        getattr(pkg, package)(data, body, startup)
        type(self).comparisons += 1
        if package == "macho":
            native.checked(["codesign", "--verify", "--strict", str(dest)])
            executed = subprocess.run([str(dest)], capture_output=True, timeout=10)
            self.assertEqual((executed.returncode, executed.stdout, executed.stderr), (value, b"", b""))
        else:
            executed, _ = pkg.run_elf(directory, data)
            self.assertEqual((executed.returncode, executed.stdout, executed.stderr),
                             (33, value.to_bytes(8, "little"), b""))
        type(self).executions += 1
        return data

    @case("MLX-CLI-001", "MLX-R21")
    def test_help_and_version(self):
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            help_output = None
            for args in (["--help"], ["-h"], ["build", "--help"], ["build", "-h"]):
                ran = cli.run(self.output, directory, args)
                self.assertEqual((ran.returncode, ran.stderr), (0, b""))
                self.assertIn(b"jasterish build SOURCE --target TARGET -o OUTPUT", ran.stdout)
                self.assertIn(b"arm64-macos", ran.stdout)
                self.assertIn(b"x86_64-linux", ran.stdout)
                self.assertIn(b"262144", ran.stdout)
                if help_output is not None:
                    self.assertEqual(ran.stdout, help_output)
                help_output = ran.stdout
            version = cli.run(self.output, directory, ["--version"])
            self.assertEqual((version.returncode, version.stdout, version.stderr),
                             (0, b"jasterish 0.1.0 (assembly bootstrap)\n", b""))
            self.assertEqual(list(directory.iterdir()), [])

    @case("MLX-CLI-002", "MLX-R21")
    def test_usage_errors_have_no_filesystem_effect(self):
        cases = [[], ["build"], ["run", "source.jstr"], ["--version", "extra"],
                 ["build", "--help", "extra"], ["build", "source.jstr"],
                 ["build", "source.jstr", "--target", "arm64-macos"],
                 ["build", "source.jstr", "-o", "out"],
                 ["build", "--target", "arm64-macos", "-o", "out"],
                 ["build", "source.jstr", "--target", "bad", "-o", "out"],
                 ["build", "source.jstr", "--target=arm64-macos", "-o", "out"],
                 ["build", "source.jstr", "--target", "arm64-macos", "-o"],
                 ["build", "source.jstr", "--target", "arm64-macos", "-o", ""],
                 ["build", "", "--target", "arm64-macos", "-o", "out"],
                 ["build", "source.jstr", "--target", "arm64-macos", "-o", "out", "extra"],
                 ["build", "source.jstr", "--target", "arm64-macos", "--target", "x86_64-linux", "-o", "out"],
                 ["build", "source.jstr", "-o", "out", "-o", "another", "--target", "arm64-macos"],
                 ["build", "source.jstr", "--target", "arm64-macos", "-o", "out", "--unknown"]]
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            (directory / "source.jstr").write_bytes(b"return 3")
            (directory / "out").write_bytes(b"existing artifact")
            before = {p.name: p.read_bytes() for p in directory.iterdir()}
            for args in cases:
                with self.subTest(args=args):
                    ran = cli.run(self.output, directory, args)
                    self.assertEqual((ran.returncode, ran.stdout), (2, b""))
                    self.assertTrue(ran.stderr.startswith(b"jasterish:"))
                    self.assertEqual({p.name: p.read_bytes() for p in directory.iterdir()}, before)

    @case("MLX-CLI-003", "MLX-R22")
    def test_both_targets_match_independent_oracles_and_execute(self):
        for target in cli.TARGETS:
            for source, result in [("", 0), ("add 1 2 return it", 3), ("return -1", 255),
                                   ("divide -7 3 return it", 254),
                                   ("add it 1 " * 4096 + "return it", 0)]:
                with self.subTest(target=target, source=source[:80]), tempfile.TemporaryDirectory(dir=self.output) as tmp:
                    self.check_program(Path(tmp), source, target, result)

    @case("MLX-CLI-004", "MLX-R22")
    def test_relocated_single_binary_option_order_and_literal_paths(self):
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            isolated = directory / "isolated"
            isolated.mkdir()
            shutil.copy2(self.output / "jasterish", isolated / "jasterish")
            work = directory / "work directory"
            work.mkdir()
            src = work / "-source ; [].jstr"
            src.write_text("add 1 2 return it")
            for target in cli.TARGETS:
                dest = work / ("output ; [] " + target)
                args = ["build", "-o", dest.name, "--target", target, "--", src.name]
                first = cli.run(isolated, work, args, env={"PATH": "/nonexistent"})
                self.assertEqual((first.returncode, first.stdout, first.stderr), (0, b"", b""))
                expected = pkg.emit(self.output, cli.TARGETS[target], src.read_text()).stdout
                self.assertEqual(dest.read_bytes(), expected)
                # A second compilation replaces the existing file atomically.
                second = cli.run(isolated, work, args, env={"PATH": "/nonexistent"})
                self.assertEqual((second.returncode, second.stdout, second.stderr), (0, b"", b""))
                self.assertEqual(dest.read_bytes(), expected)
                self.assertEqual(stat.S_IMODE(dest.stat().st_mode), 0o700)
            self.assertEqual([p.name for p in isolated.iterdir()], ["jasterish"])
            self.assertEqual(list(work.glob(".jasterish-*.tmp")), [])
            # Literal dash paths are filenames, not implicit stdin/stdout.
            (work / "-").write_text("return 4")
            ran = cli.run(isolated, work, ["build", "--target", "arm64-macos", "-o", "dash-out", "--", "-"])
            self.assertEqual(ran.returncode, 0, ran.stderr)
            (work / "valid.jstr").write_text("return 5")
            ran = cli.build(isolated, work, "valid.jstr", "-", "arm64-macos")
            self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (0, b"", b""))
            self.assertEqual((work / "-").read_bytes(), pkg.emit(self.output, "macho", "return 5").stdout)

    @case("MLX-CLI-005", "MLX-R22")
    def test_complete_input_and_byte_limit(self):
        for target in cli.TARGETS:
            for size in (262143, 262144):
                source = " " * (size - len("return 73\n")) + "return 73\n"
                with self.subTest(target=target, size=size), tempfile.TemporaryDirectory(dir=self.output) as tmp:
                    self.check_program(Path(tmp), source, target, 73)
            with tempfile.TemporaryDirectory(dir=self.output) as tmp:
                directory = Path(tmp)
                (directory / "source").write_bytes(b" " * 262145)
                (directory / "out").write_bytes(b"preserve")
                ran = cli.build(self.output, directory, "source", "out", target)
                self.assertEqual((ran.returncode, ran.stdout), (2, b""))
                self.assertIn(b"source exceeds 262144 bytes", ran.stderr)
                self.assertEqual((directory / "out").read_bytes(), b"preserve")
                self.assertEqual(list(directory.glob(".jasterish-*.tmp")), [])

    @case("MLX-CLI-006", "MLX-R23")
    def test_invalid_source_preserves_existing_output_and_permissions(self):
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            dest = directory / "out"
            dest.write_bytes(b"existing executable")
            dest.chmod(0o640)
            before = dest.stat()
            for source in ("return unknown", "global integer counter", "add " * 4097):
                (directory / "source").write_text(source)
                ran = cli.build(self.output, directory, "source", dest)
                self.assertEqual((ran.returncode, ran.stdout), (2, b""))
                self.assertTrue(ran.stderr)
                self.assertEqual(dest.read_bytes(), b"existing executable")
                self.assertEqual((dest.stat().st_ino, stat.S_IMODE(dest.stat().st_mode)), (before.st_ino, 0o640))
                self.assertEqual(list(directory.glob(".jasterish-*.tmp")), [])

    @case("MLX-CLI-007", "MLX-R23")
    def test_source_aliases_and_output_symlinks_are_rejected(self):
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            src = directory / "source"
            src.write_text("return 3")
            os.link(src, directory / "hardlink")
            (directory / "symlink").symlink_to(src)
            (directory / "dangling").symlink_to(directory / "absent")
            for source, destination in [(src, src), ("source", "./source"),
                                        ("source", "hardlink"), ("source", "symlink"),
                                        ("source", "dangling"), ("symlink", "source")]:
                ran = cli.build(self.output, directory, source, destination)
                self.assertEqual((ran.returncode, ran.stdout), (2, b""))
                self.assertTrue(b"aliases" in ran.stderr or b"symlink" in ran.stderr)
                self.assertEqual(src.read_text(), "return 3")
                self.assertTrue((directory / "symlink").is_symlink())
                self.assertTrue((directory / "dangling").is_symlink())
                self.assertFalse((directory / "absent").exists())
                self.assertEqual(list(directory.glob(".jasterish-*.tmp")), [])
            # Source symlinks are accepted for a distinct output.
            ran = cli.build(self.output, directory, "symlink", "valid")
            self.assertEqual((ran.returncode, ran.stderr), (0, b""))

    @case("MLX-CLI-008", "MLX-R23")
    def test_filesystem_errors_and_nonregular_paths(self):
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            (directory / "source").write_text("return 3")
            (directory / "folder").mkdir()
            os.mkfifo(directory / "pipe")
            for source in ("missing", "folder", "pipe"):
                ran = cli.build(self.output, directory, source, "out")
                self.assertEqual((ran.returncode, ran.stdout), (2, b""))
                self.assertTrue(ran.stderr)
                self.assertFalse((directory / "out").exists())
            for destination in ("folder", "pipe", "folder/", ".", "..", "missing/out", "x" * 1024):
                ran = cli.build(self.output, directory, "source", destination)
                self.assertEqual((ran.returncode, ran.stdout), (2, b""))
                self.assertTrue(ran.stderr)
                self.assertEqual(list(directory.glob(".jasterish-*.tmp")), [])
            # Parent components may contain dot/dotdot, spaces, or symlinks.
            (directory / "linked folder").symlink_to(directory / "folder", target_is_directory=True)
            ran = cli.build(self.output, directory, "source", "linked folder/../folder/out")
            self.assertEqual((ran.returncode, ran.stderr), (0, b""))
            self.assertTrue((directory / "folder/out").is_file())

    @case("MLX-CLI-009", "MLX-R24")
    def test_interrupted_short_transfers_complete_the_program(self):
        source = " " * 8192 + "return 73"
        for name in ("read_interrupt_short", "write_interrupt_short"):
            for target in cli.TARGETS:
                with self.subTest(name=name, target=target), tempfile.TemporaryDirectory(dir=self.output) as tmp:
                    self.check_program(Path(tmp), source, target, 73, name="cli-" + name)

    @case("MLX-CLI-010", "MLX-R24")
    def test_injected_failures_preserve_output_and_remove_owned_staging(self):
        faults = {"read_error": b"source read", "write_zero": b"output write",
                  "write_partial_error": b"output write", "chmod_error": b"make output executable",
                  "fsync_error": b"sync output", "close_error": b"close output",
                  "rename_error": b"publish output", "create_error": b"create output staging",
                  "stat_output_error": b"inspect output", "source_close_error": b"source close",
                  "source_stat_error": b"inspect source", "stage_exhausted": b"names exhausted"}
        for target in cli.TARGETS:
            for name, diagnostic in faults.items():
                for existing in (False, True):
                    with self.subTest(target=target, fault=name, existing=existing), tempfile.TemporaryDirectory(dir=self.output) as tmp:
                        directory = Path(tmp)
                        (directory / "source").write_text("return 3")
                        dest = directory / "out"
                        if existing:
                            dest.write_bytes(b"keep")
                            dest.chmod(0o640)
                        ran = cli.build(self.output, directory, "source", "out", target, name="cli-" + name)
                        self.assertEqual((ran.returncode, ran.stdout), (2, b""))
                        self.assertIn(diagnostic, ran.stderr)
                        if existing:
                            self.assertEqual(dest.read_bytes(), b"keep")
                            self.assertEqual(stat.S_IMODE(dest.stat().st_mode), 0o640)
                        else:
                            self.assertFalse(dest.exists())
                        self.assertEqual(list(directory.glob(".jasterish-*.tmp")), [])
                        self.assertEqual((directory / "source").read_text(), "return 3")

    @case("MLX-CLI-011", "MLX-R24")
    def test_eof_probe_and_cleanup_failures_are_visible(self):
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            (directory / "source").write_bytes(b" " * 262144)
            (directory / "out").write_bytes(b"keep")
            ran = cli.build(self.output, directory, "source", "out", name="cli-eof_probe_error")
            self.assertEqual((ran.returncode, ran.stdout), (2, b""))
            self.assertIn(b"source read failed", ran.stderr)
            self.assertEqual((directory / "out").read_bytes(), b"keep")
            (directory / "source").write_text("return 3")
            ran = cli.build(self.output, directory, "source", "out", name="cli-cleanup_error")
            self.assertEqual((ran.returncode, ran.stdout), (2, b""))
            self.assertIn(b"output write failed", ran.stderr)
            self.assertIn(b"failed to remove staging file", ran.stderr)
            staged = list(directory.glob(".jasterish-*.tmp"))
            self.assertEqual(len(staged), 1)
            self.assertIn(staged[0].name.encode(), ran.stderr)
            self.assertEqual(staged[0].stat().st_size, 8)
            self.assertEqual((directory / "out").read_bytes(), b"keep")

    @case("MLX-CLI-012", "MLX-R23")
    def test_exclusive_staging_preserves_collisions_and_avoids_output_name(self):
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            (directory / "source").write_text("return 3")
            first = directory / ".jasterish-12345678-00.tmp"
            second = directory / ".jasterish-12345678-01.tmp"
            first.write_bytes(b"existing collision")
            (directory / "sentinel").write_bytes(b"symlink target")
            second.symlink_to(directory / "sentinel")
            ran = cli.build(self.output, directory, "source", "out", name="cli-collisions")
            self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (0, b"", b""))
            self.assertEqual(first.read_bytes(), b"existing collision")
            self.assertTrue(second.is_symlink())
            self.assertEqual((directory / "sentinel").read_bytes(), b"symlink target")
            self.assertEqual(sorted(directory.glob(".jasterish-*.tmp")), sorted([first, second]))
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            (directory / "source").write_text("return 3")
            destination = ".jasterish-12345678-00.tmp"
            ran = cli.build(self.output, directory, "source", destination, name="cli-stage_matches_output")
            self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (0, b"", b""))
            self.assertEqual((directory / destination).read_bytes(), pkg.emit(self.output, "macho", "return 3").stdout)
            self.assertEqual([p.name for p in directory.glob(".jasterish-*.tmp")], [destination])

    @case("MLX-CLI-013", "MLX-R23")
    def test_concurrent_publication_exposes_one_complete_program(self):
        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            sources = []
            expected = {}
            for value in range(10, 18):
                path = directory / f"source-{value}"
                path.write_text(f"return {value}")
                sources.append(path)
                expected[pkg.emit(self.output, "macho", path.read_text()).stdout] = value
            with ThreadPoolExecutor(max_workers=8) as workers:
                futures = [workers.submit(cli.build, self.output, directory, path, "shared") for path in sources]
                for future in futures:
                    ran = future.result()
                    self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (0, b"", b""))
            data = (directory / "shared").read_bytes()
            self.assertIn(data, expected)
            self.assertEqual(list(directory.glob(".jasterish-*.tmp")), [])
            native.checked(["codesign", "--verify", "--strict", str(directory / "shared")])
            ran = subprocess.run([str(directory / "shared")], capture_output=True, timeout=10)
            self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (expected[data], b"", b""))

    @case("MLX-CLI-014", "MLX-R24")
    def test_closed_standard_descriptors_do_not_redirect_file_output(self):
        def close_all():
            for fd in (0, 1, 2):
                os.close(fd)

        with tempfile.TemporaryDirectory(dir=self.output) as tmp:
            directory = Path(tmp)
            (directory / "source").write_text("return 3")
            ran = cli.build(self.output, directory, "source", "out", preexec_fn=close_all)
            self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (0, b"", b""))
            self.assertEqual((directory / "out").read_bytes(), pkg.emit(self.output, "macho", "return 3").stdout)
            (directory / "source").write_text("return unknown")
            before = (directory / "out").read_bytes()
            ran = cli.build(self.output, directory, "source", "out", preexec_fn=close_all)
            self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (2, b"", b""))
            self.assertEqual((directory / "out").read_bytes(), before)
            ran = cli.run(self.output, directory, ["--help"], preexec_fn=lambda: os.close(1))
            self.assertEqual((ran.returncode, ran.stdout), (2, b""))
            self.assertIn(b"stdout write failed", ran.stderr)
