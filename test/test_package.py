"""Executable containers are checked independently and exercised as programs."""

import hashlib
from pathlib import Path
import shutil
import signal
import struct
import subprocess
import tempfile
import unittest

from case_catalog import case
import codegen_support as cg
import native_support as native
import package_support as pkg


class Packaging(unittest.TestCase):
    output = None
    comparisons = 0
    executions = 0
    hash_vectors = 0

    def check_program(self, target, source, expected=None):
        ir = cg.reference_ir(self.output, source)
        result = cg.arithmetic_result(ir) & 255
        if expected is not None:
            self.assertEqual(result, expected & 255)
        compiled = pkg.emit(self.output, target, source)
        self.assertEqual((compiled.returncode, compiled.stderr), (0, b""))
        with tempfile.TemporaryDirectory(dir=self.output) as temporary:
            directory = Path(temporary)
            body = cg.assemble(directory, pkg.TARGETS[target],
                               cg.assembly_oracle(pkg.TARGETS[target], ir))
            startup = (self.output / (target + "-startup.bin")).read_bytes()
            metadata = getattr(pkg, target)(compiled.stdout, body, startup)
            type(self).comparisons += 1
            if target == "macho":
                ran = pkg.run_macho(directory, compiled.stdout)
                self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (result, b"", b""))
            else:
                ran, _ = pkg.run_elf(directory, compiled.stdout)
                self.assertEqual((ran.returncode, ran.stdout, ran.stderr),
                                 (33, result.to_bytes(8, "little"), b""))
            type(self).executions += 1
        return compiled.stdout, metadata

    @case("MLX-PKG-001", "MLX-R17")
    def test_macho_signature_format_and_native_process_status(self):
        for source, expected in [("", 0), ("return", 0), ("add 1 2 return it", 3),
                                 ("return -1", 255), ("return 256", 0),
                                 ("divide -7 3 return it", 254),
                                 ("return 9223372036854775807", 255),
                                 ("add 7 8 return it multiply it 3", 15)]:
            with self.subTest(source=source):
                self.check_program("macho", source, expected)

    @case("MLX-PKG-002", "MLX-R18")
    def test_elf_format_and_loaded_entrypoint(self):
        for source, expected in [("", 0), ("return", 0), ("add 1 2 return it", 3),
                                 ("return -1", 255), ("return 256", 0),
                                 ("divide -7 3 return it", 254),
                                 ("return -9223372036854775808", 0),
                                 ("add 7 8 return it multiply it 3", 15)]:
            with self.subTest(source=source):
                self.check_program("elf", source, expected)

    @case("MLX-PKG-003", "MLX-R19")
    def test_determinism_across_invocation_paths_without_tool_search_path(self):
        source = "add 123 456 multiply it -7 divide it 3 return it"
        with tempfile.TemporaryDirectory(dir=self.output) as temporary:
            directory = Path(temporary)
            for target in pkg.TARGETS:
                original = pkg.emit(self.output, target, source)
                self.assertEqual((original.returncode, original.stderr), (0, b""))
                name = native.STAGES[target]
                shutil.copy2(self.output / name, directory / name)
                for _ in range(3):
                    relocated = pkg.emit(directory, target, source, cwd=directory,
                                         env={"PATH": "/nonexistent"})
                    self.assertEqual((relocated.returncode, relocated.stdout, relocated.stderr),
                                     (0, original.stdout, b""))

    @case("MLX-PKG-004", "MLX-R20")
    def test_capacity_and_page_boundaries(self):
        # 583 arithmetic records exactly fill a Mach-O code page; 584 crosses it.
        pages = {}
        for count in (1, 511, 512, 513, 582, 583, 584, 4096):
            for target in pkg.TARGETS:
                with self.subTest(target=target, count=count):
                    _, metadata = self.check_program(target, "add it 1 " * count + "return it", count)
                    if target == "macho":
                        pages[count] = metadata["pages"]
        self.assertEqual(pages[583], 8)
        self.assertEqual(pages[584], 12)
        for target in pkg.TARGETS:
            self.check_program(target, "end " * 4096 + "return it", 0)
            # Full-width immediate loads and division guards exercise the
            # largest record encoding, output move, and signature footprint.
            self.check_program(target, "divide 1 1 " * 4096 + "return it", 1)

    @case("MLX-PKG-005", "MLX-R19")
    def test_rejected_input_emits_no_executable_prefix(self):
        sources = ["global integer counter", "return unknown", 'return "text"',
                   "return register x0", "return argument 0", "add 1 into counter",
                   "if store 1 into missing return 2 end", "define f with float value return 1 end",
                   'inline "ret"', "print 1", "modulo 6 2", "not 1", "double counter"]
        for target in pkg.TARGETS:
            for source in sources:
                with self.subTest(target=target, source=source):
                    failed = pkg.emit(self.output, target, "add 1 2 " + source)
                    self.assertEqual((failed.returncode, failed.stdout), (2, b""))
                    self.assertRegex(failed.stderr, b"unsupported construct in IR v1|invalid local memory construct|invalid control flow or function")
            for source in ("add " * 4097, "end " * 4097):
                failed = pkg.emit(self.output, target, source)
                self.assertEqual((failed.returncode, failed.stdout), (2, b""))
                self.assertIn(b"IR instruction capacity exceeded", failed.stderr)

    @case("MLX-PKG-006", "MLX-R20")
    def test_sha256_published_vectors_and_padding_boundaries(self):
        vectors = [b"", b"abc", b"a" * 1000000]
        published = ["e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
                     "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                     "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"]
        for source, digest in zip(vectors, published):
            self.assertEqual(hashlib.sha256(source).hexdigest(), digest)
        vectors += [bytes(i % 251 for i in range(size)) for size in
                    (1, 55, 56, 63, 64, 65, 119, 120, 127, 128, 129, 4095, 4096, 4097)]
        for source in vectors:
            with self.subTest(length=len(source)), tempfile.TemporaryFile() as stdin:
                stdin.write(source)
                stdin.seek(0)
                ran = subprocess.run([str(self.output / "sha256_probe")], stdin=stdin,
                                     capture_output=True, timeout=10)
                self.assertEqual((ran.returncode, ran.stderr), (0, b""))
                self.assertEqual(ran.stdout, hashlib.sha256(source).digest())
                type(self).hash_vectors += 1

    @case("MLX-PKG-007", "MLX-R20")
    def test_corruption_is_detected_by_format_hashes_and_platform_verifier(self):
        source = "add 1 2 return it"
        ir = cg.reference_ir(self.output, source)
        with tempfile.TemporaryDirectory(dir=self.output) as temporary:
            directory = Path(temporary)
            for target in pkg.TARGETS:
                data = pkg.emit(self.output, target, source).stdout
                body = cg.assemble(directory, pkg.TARGETS[target],
                                   cg.assembly_oracle(pkg.TARGETS[target], ir))
                startup = (self.output / (target + "-startup.bin")).read_bytes()
                validator = getattr(pkg, target)
                metadata = validator(data, body, startup)
                for truncated in (data[:20], data[:100], data[:-1]):
                    with self.assertRaises(ValueError):
                        validator(truncated, body, startup)
                # Independent field and payload checks must reject corruption.
                offsets = (24, 432, 0x4000, 0x4010) if target == "macho" else (24, 68, 96, 0x1000, 0x1020)
                for offset in offsets:
                    corrupted = bytearray(data)
                    corrupted[offset] ^= 1
                    with self.subTest(target=target, offset=offset), self.assertRaises(ValueError):
                        validator(corrupted, body, startup)
                if target == "macho":
                    # Both code-page corruption and hash-slot corruption must
                    # fail Apple's independent signature verifier as well.
                    for offset in (0x4000, 0x4010, metadata["signature"] + 124):
                        corrupted = bytearray(data)
                        corrupted[offset] ^= 1
                        path = directory / f"corrupt-{offset}.macho"
                        path.write_bytes(corrupted)
                        checked = subprocess.run(["codesign", "--verify", "--strict", str(path)],
                                                 capture_output=True, timeout=10)
                        self.assertNotEqual(checked.returncode, 0)
                        with self.assertRaises(ValueError):
                            validator(corrupted, body, startup)

    @case("MLX-PKG-008", "MLX-R20")
    def test_arithmetic_faults_do_not_become_normal_process_exit(self):
        for source in ("divide 7 0 return it", "divide -9223372036854775808 -1 return it"):
            for target in pkg.TARGETS:
                with self.subTest(target=target, source=source), tempfile.TemporaryDirectory(dir=self.output) as temporary:
                    data = pkg.emit(self.output, target, source)
                    self.assertEqual((data.returncode, data.stderr), (0, b""))
                    if target == "macho":
                        ran = pkg.run_macho(Path(temporary), data.stdout)
                        self.assertEqual(ran.returncode, -signal.SIGTRAP)
                    else:
                        ran, log = pkg.run_elf(Path(temporary), data.stdout)
                        self.assertNotEqual(ran.returncode, 33)
                        self.assertIn("v=00", log)
                    self.assertEqual((ran.stdout, ran.stderr), (b"", b""))
