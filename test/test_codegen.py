"""Real instruction encoding and execution tests for both native backends."""

from pathlib import Path
import random
import signal
import tempfile
import unittest
from unittest.mock import patch

from case_catalog import case
import codegen_support as cg


class Codegen(unittest.TestCase):
    output = None
    comparisons = 0
    executions = 0

    def check_program(self, source, expected=None, repeat=False):
        ir = cg.reference_ir(self.output, source)
        calculated = cg.arithmetic_result(ir)
        if expected is not None:
            self.assertEqual(calculated, expected & (2**64 - 1))
        for target in cg.TARGETS:
            with self.subTest(target=target, source=source[:100]):
                emitted = cg.emit(self.output, target, source)
                self.assertEqual(emitted.returncode, 0, emitted.stderr)
                self.assertEqual(emitted.stderr, b"")
                self.assertTrue(emitted.stdout)
                if repeat:
                    again = cg.emit(self.output, target, source)
                    self.assertEqual((again.returncode, again.stdout, again.stderr),
                                     (0, emitted.stdout, b""))
                with tempfile.TemporaryDirectory(dir=self.output) as temporary:
                    directory = Path(temporary)
                    assembled = cg.assemble(directory, target, cg.assembly_oracle(target, ir))
                    type(self).comparisons += 1
                    self.assertEqual(emitted.stdout, assembled, "Independent assembler mismatch")
                    if target == "arm64":
                        ran = cg.run_arm64(directory, emitted.stdout)
                        status = 0
                    else:
                        ran, _ = cg.run_x86_64(directory, self.output, emitted.stdout)
                        status = 33  # The fixture's explicit isa-debug-exit success.
                    type(self).executions += 1
                    self.assertEqual(ran.returncode, status, ran.stderr)
                    self.assertEqual(ran.stderr, b"")
                    self.assertEqual(ran.stdout, calculated.to_bytes(8, "little"))

    @case("MLX-CODE-001", "MLX-R13")
    def test_empty_return_and_full_width_constants(self):
        for source, result in [("", 0), ("return", 0), ("end with to", 0),
                               ("return 42", 42), ("return -1", -1),
                               ("return -9223372036854775808", -(2**63)),
                               ("return 9223372036854775807", 2**63 - 1),
                               ("return 0x0123456789abcdef", 0x0123456789abcdef),
                               ("return 0xffffffffffffffff", -1)]:
            self.check_program(source, result)

    @case("MLX-CODE-002", "MLX-R13")
    def test_signed_arithmetic_and_wrapping(self):
        cases = [("add 1 2", 3), ("subtract 1 8", -7), ("multiply -9 7", -63),
                 ("negate 7", -7), ("negate -7", 7), ("divide -7 3", -2),
                 ("divide 7 -3", -2), ("divide -7 -3", 2), ("divide 1 2", 0),
                 ("add 127 1", 128), ("add 9223372036854775807 1", -(2**63)),
                 ("subtract -9223372036854775808 1", 2**63 - 1),
                 ("multiply 9223372036854775807 2", -2),
                 ("negate -9223372036854775808", -(2**63)),
                 ("divide -9223372036854775808 1", -(2**63)),
                 ("divide -9223372036854775808 3", -3074457345618258602),
                 ("subtract 0 0x0123456789abcdef", -0x0123456789abcdef),
                 ("divide -9223372036854775808 -2", 2**62),
                 ("divide -9223372036854775808 -9223372036854775808", 1),
                 ("divide 7 -1", -7)]
        for source, result in cases:
            self.check_program(source + " return it", result)

    @case("MLX-CODE-003", "MLX-R13")
    def test_implicit_results_missing_operands_and_return_selection(self):
        cases = [("add 1 2 multiply it 3 subtract that 2 return it", 7),
                 ("add it that return it", 0), ("add return it", 0),
                 ("add 7 return it", 7), ("negate return it", 0),
                 ("add 1 2 end return that", 3), ("add 1 2 3 return it", 3),
                 ("return 1 return 2", 1), ("return 1 add 2 3", 1),
                 ("add 1 2 return it add 3 4", 3), ("return add 2 3", 0),
                 ("add 1 2 add it it return that", 6)]
        for source, result in cases:
            self.check_program(source, result)

    @case("MLX-CODE-004", "MLX-R14")
    def test_capacity_stack_displacements_and_frame_boundaries(self):
        # Cross x86 displacement sizes and both ARM64 frame immediate fields.
        for count in (1, 15, 16, 17, 511, 512, 513, 4095, 4096):
            self.check_program("add it 1 " * count + "return it", count)
        self.check_program("end " * 4096 + "return it", 0)
        self.check_program("add it 1 end " * 2048 + "return it", 2048)
        for target in cg.TARGETS:
            for source in ("add " * 4097, "end " * 4097, "add end " * 2048 + "end"):
                with self.subTest(target=target, count=4097):
                    result = cg.emit(self.output, target, source)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, b"")
                    self.assertIn(b"IR instruction capacity exceeded", result.stderr)

    @case("MLX-CODE-005", "MLX-R14")
    def test_unsupported_constructs_cannot_leak_machine_code(self):
        sources = ["global integer counter", "return unknown", 'return "text"',
                   "return register x0", "return argument 0", "add 1 into counter",
                   "if store 1 into missing return 2 end", "define f with float value return 1 end",
                   'inline "ret"', "print 1", "modulo 6 2", "not 1", "double counter"]
        for target in cg.TARGETS:
            for source in sources:
                with self.subTest(target=target, source=source):
                    result = cg.emit(self.output, target, "add 1 2 " + source)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, b"")
                    self.assertRegex(result.stderr, b"unsupported construct in IR v1|invalid local memory construct|invalid control flow or function")

    @case("MLX-CODE-006", "MLX-R15")
    def test_repeatable_random_programs_on_both_instruction_sets(self):
        generator = random.Random(20261215)
        for _ in range(20):
            statements = []
            for _ in range(12):
                operator = generator.choice(["add", "subtract", "multiply", "divide", "negate"])
                lhs = generator.choice(["it", "that", str(generator.randrange(-(2**63), 2**63))])
                rhs = generator.choice([number for number in range(-20, 21) if number])
                statements.append(f"{operator} {lhs}" + ("" if operator == "negate" else f" {rhs}"))
            self.check_program(" ".join(statements) + " return it", repeat=True)

    @case("MLX-CODE-007", "MLX-R13")
    def test_invalid_division_traps_on_both_targets(self):
        for source in ["divide 7 0 return it", "divide -9223372036854775808 -1 return it",
                       "subtract 1 1 divide 8 it return it"]:
            ir = cg.reference_ir(self.output, source)
            with self.assertRaises(ArithmeticError):
                cg.arithmetic_result(ir)
            for target in cg.TARGETS:
                with self.subTest(target=target, source=source):
                    emitted = cg.emit(self.output, target, source)
                    self.assertEqual((emitted.returncode, emitted.stderr), (0, b""))
                    with tempfile.TemporaryDirectory(dir=self.output) as temporary:
                        directory = Path(temporary)
                        self.assertEqual(emitted.stdout,
                                         cg.assemble(directory, target, cg.assembly_oracle(target, ir)))
                        type(self).comparisons += 1
                        if target == "arm64":
                            ran = cg.run_arm64(directory, emitted.stdout)
                            self.assertEqual(ran.returncode, -signal.SIGTRAP)
                        else:
                            ran, log = cg.run_x86_64(directory, self.output, emitted.stdout)
                            self.assertEqual(ran.returncode, 0)  # Guest triple-fault ends this fixture.
                            self.assertRegex(log, r"v=00|new 0x0(?:\s|$)")
                        type(self).executions += 1
                        self.assertEqual(ran.stdout, b"")

    @case("MLX-CODE-008", "MLX-R15")
    def test_execution_fixtures_detect_callee_saved_register_corruption(self):
        for target, source, status in [
            ("arm64", "mov x20, #0\nmov x0, #7\nret", 99),
            ("x86_64", "xorq %rbx, %rbx\nmovq $7, %rax\nret", 35),
        ]:
            with self.subTest(target=target), tempfile.TemporaryDirectory(dir=self.output) as temporary:
                directory = Path(temporary)
                code = cg.assemble(directory, target, source)
                if target == "arm64":
                    ran = cg.run_arm64(directory, code)
                else:
                    ran, _ = cg.run_x86_64(directory, self.output, code)
                self.assertEqual(ran.returncode, status)
                self.assertEqual(ran.stdout, b"")

    @case("MLX-CODE-009", "MLX-R15")
    def test_unreviewed_old_or_unidentified_qemu_is_rejected(self):
        for version in ["11.1.3", "10.0.13", "11.1.4-rc1", "unknown"]:
            with self.subTest(version=version), patch.object(cg.shutil, "which", return_value="qemu"), \
                    patch.object(cg.native, "checked", return_value=f"QEMU emulator version {version}\n"):
                with self.assertRaisesRegex(RuntimeError, "security baseline"):
                    cg.prepare(self.output)
