"""Native compiler contract tests and regression tests for verification itself."""

import contextlib
import io
import json
import os
from pathlib import Path
import random
import re
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

from case_catalog import case, catalog, validate_source
import native_support as native
import run_tests as legacy


class NativeStages(unittest.TestCase):
    output = None
    comparisons = 0

    def compare(self, mode, source):
        type(self).comparisons += 1
        if mode == "ir":
            import memory_support as memory
            import flow_support
            statements = memory.typed_statements(self.output, source)
            if flow_support.required(statements):
                actual = native.execute([str(self.output / native.STAGES[mode])], source)
                self.assertEqual(actual, flow_support.Program(statements).dump())
                return actual
        return native.compare(
            [str(self.output / native.STAGES[mode])],
            [str(self.output / "reference-oracle"), mode], source,
        )

    def corpus(self, modes, sources):
        for mode in modes:
            for source in sources:
                with self.subTest(mode=mode, source=source[:100]):
                    self.compare(mode, source)

    @case("MLX-REF-001", "MLX-R3")
    def test_upstream_reference_unit_tests(self):
        result = native.checked([str(self.output / "reference-tests"), "--quiet"])
        self.assertIn("65 passed; 0 failed; 0 ignored", result)

    @case("MLX-REF-002", "MLX-R3")
    def test_reference_provenance(self):
        import hashlib
        data = json.loads((native.ROOT / "test/reference/PROVENANCE.json").read_text())
        self.assertEqual(data["revision"], "0107c79000d59095e45413e7a8161519552d4ed9")
        self.assertGreaterEqual(len(data["files"]), 12)
        for record in data["files"]:
            path = native.ROOT / record["path"]
            self.assertEqual(hashlib.sha256(path.read_bytes()).hexdigest(), record["sha256"], record["path"])

    @case("MLX-RAW-001", "MLX-R2")
    def test_raw_documented_golden(self):
        expected = (
            "85ee37bf:85ee37bf:00000000:00000000:00000000:00000000:00000013\n"
            "87e38583:87e38583:0000000a:00000000:00000000:00000008:00000000\n"
        )
        self.assertEqual(self.compare("raw", "return 42"), expected)

    @case("MLX-RAW-002", "MLX-R2")
    def test_hex_value_overflow_and_leading_zeros(self):
        values = ["0x", "0XG", "0x1", "0x00000000000000001",
                  "0x" + "0" * 64 + "f", "0xffffffffffffffff",
                  "0x8000000000000000", "0x10000000000000000",
                  "0x00010000000000000000", "0xFFFFFFFFFFFFFFFFF",
                  "0xFFFFFFFFFFFFFFFFF0x10", "prefix0xFFsuffix"]
        self.corpus(["raw", "parser", "typed"], ["return " + value for value in values])

    @case("MLX-RAW-003", "MLX-R2")
    def test_numeric_boundaries_and_commas(self):
        values = ["0", "-0", "+0", "1,234", "-1,234", ",", "+", "--1", "1.0",
                  "127", "128", "-128", "-129", "32767", "32768", "-32769",
                  "2147483647", "2147483648", "-2147483649",
                  "9223372036854775807", "9223372036854775808",
                  "-9223372036854775808", "-9223372036854775809"]
        self.corpus(["raw", "parser", "typed"], ["return " + value for value in values])

    @case("MLX-RAW-004", "MLX-R2")
    def test_strings_comments_case_and_whitespace(self):
        self.corpus(["raw", "parser", "typed"], [
            "", " \t\r\n", "# comment", "return 7 # tail\nreturn 8",
            'print "hash # inside" # outside\nreturn 1', 'print "MiXeD Case"',
            'print "unterminated', 'print ""', '"return" 42', '"end" return 1',
            'return 0Xff\r\nRETURN +42', 'print "0x10"', 'a"text"b',
            'print "first\nsecond"', 'return\t42\n',
        ])

    @case("MLX-RAW-005", "MLX-R2")
    def test_full_keyword_table(self):
        source = (native.ROOT / "test/reference/upstream/jstar/token_map.rs").read_text()
        entries = source.split("let entries:", 1)[1].split("let mut map", 1)[0]
        words = sorted(set(re.findall(r'"([a-z]+)"', entries)))
        self.assertEqual(len(words), 85)
        self.corpus(["raw"], words + [word.upper() for word in words])

    @case("MLX-PARSE-001", "MLX-R2")
    def test_parser_documented_golden(self):
        self.assertEqual(self.compare("parser", "return 42"), "program\n  S RET\n    O IMM 42\n")
        self.assertEqual(self.compare("typed", "return 42"), "tprogram\n  T RET ty=01\n    O IMM 42 ty=01\n")

    @case("MLX-PARSE-002", "MLX-R2")
    def test_declarations_addressing_and_type_inference(self):
        self.corpus(["parser", "typed"], [
            "a integer counter store 42 into counter return counter",
            "the long total store 32768 into total return total",
            "array 4 data store 1 into data by 2 return data",
            "a buffer 256 return buffer", "load from counter into result",
            "add 1 into counter compare counter 10 return it",
            "return register x0", "return argument 2", 'print "hello world"',
            "boolean flag return flag", "char letter return letter",
            "integer value long value return value", "return unknown",
        ])

    @case("MLX-PARSE-003", "MLX-R2")
    def test_control_flow_and_desugaring(self):
        self.corpus(["parser", "typed"], [
            "if compare counter 0 return 1 else return 2 end",
            "while less counter 10 add 1 into counter end",
            "for index from 0 to 4 print index end",
            "for index from 1 to 5 by 2 print index end",
            "if equal 1 1 while less 0 1 return 9 end else return 7 end",
            "and return 1 return 2 end", "or return 3 end",
            "if end", "while end", "for counter from 0 to 0 end",
        ])

    @case("MLX-PARSE-004", "MLX-R2")
    def test_functions_assembly_and_arguments(self):
        self.corpus(["parser", "typed"], [
            "define greet print hello end call greet",
            "define add_nums with integer left integer right add left right return it end call add_nums 2 3",
            "define identity with long value return argument 0 end",
            'inline "mov x0, #1" return register x0',
            'define outer define inner return 1 end call inner end',
            "call target argument 0 register x1 into counter",
        ])

    @case("MLX-PARSE-005", "MLX-R2")
    def test_malformed_input_recovers(self):
        self.corpus(["parser", "typed"], [
            "define", "register", "array", "array nope", "for", "return argument -1",
            "for x from nope to 10 end return 42", "if register end return 42",
            "define with end return 42", "array -1 x return 42", "end end return",
            "into from at return 7", "inline", "if if end else end return 4",
        ])

    @case("MLX-MORPH-001", "MLX-R2")
    def test_morphology_documented_golden(self):
        expected = (
            "b40eb21c:b40eb21c:00000007:00000000:00000020\n"
            "f739c3bc:f739c3bc:00000000:00000000:00000020\n"
            "30be372f:30be372f:00000000:00000000:00000020\n"
            "b6f3934e:b6f3934e:00000000:00000000:00000020\n"
            "c6be9a5a:a73f5c0d:00000000:00000000:00000002\n"
            "31f6520f:31f6520f:00000005:00000004:00000020\n"
            "b40eb21c:b40eb21c:00000007:00000004:00000020\n"
            "6acc1ccf:6acc1ccf:00000000:00000004:00000020\n"
            "e668bd09:e668bd09:00000000:00000004:00000020\n"
        )
        self.assertEqual(self.compare("morphology", "the quick brown fox jumps over the lazy dog"), expected)

    @case("MLX-MORPH-002", "MLX-R2")
    def test_affixes_contractions_and_semantic_roles(self):
        self.corpus(["morphology"], [
            "", "1234 ,.!", "RETURN 42", "unhappy happiness reusable movement quickly",
            "don't can't won't well-known state-of-the-art", "the dog runs in the park",
            "she works during the night", "the worker cuts with a knife",
            "a happy child runs quickly", "we go to school and they return",
            "hey wow oh yes", "one two three dogs", "dislike replay enjoyable fearless",
            "they have been doing the work", "up down out off", "buffer counter result",
        ])

    @case("MLX-MORPH-003", "MLX-R2")
    def test_apostrophe_then_hyphen_matches_reference(self):
        self.corpus(["morphology"], [
            "don't-run", "DON'T-RUN", "cat'-dog", "cat'-", "cat'--dog",
            "don't-", "don't-!", "don't--run", "don't-run-again",
            "don't-run's", "cat'", "don't", "cat-", "well-known",
            "the cat'-dog and don't-run quickly", "cat' dog", "cat'!",
        ])

    @case("MLX-MORPH-004", "MLX-R2")
    def test_long_clitic_keeps_suffix_and_contraction_flags(self):
        for length in [1, 2, 253, 254, 255, 256, 257, 510, 511, 512, 513, 1023]:
            with self.subTest(clitic_length=length):
                output = self.compare("morphology", "cat'" + "a" * length)
                self.assertEqual(len(output.splitlines()), 1)
                self.assertEqual(int(output.strip().split(":")[-1], 16), 0x12)

    @case("MLX-MORPH-005", "MLX-R2")
    def test_token_capacity_is_not_successful_truncation(self):
        # Whitespace occupies a token slot: these exercise 65534/65535/65536.
        for source, words in [("cat " * 32767, 32767),
                              ("cat " * 32767 + "cat", 32768),
                              ("cat " * 32768, 32768)]:
            with self.subTest(tokens=words * 2 - int(not source.endswith(" "))):
                self.assertEqual(len(self.compare("morphology", source).splitlines()), words)
        for source in ["cat " * 32768 + "cat", "cat " * 32769, "cat " * 40000]:
            with self.subTest(input_bytes=len(source)):
                with tempfile.TemporaryFile() as stdin:
                    stdin.write(source.encode("ascii"))
                    stdin.seek(0)
                    result = subprocess.run([str(self.output / native.STAGES["morphology"])],
                                            stdin=stdin, capture_output=True, timeout=5)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b"")
                self.assertIn(b"token capacity exceeded", result.stderr)

    @case("MLX-MORPH-006", "MLX-R2")
    def test_word_endings_at_input_byte_limit(self):
        self.corpus(["morphology"], [
            "z" * 262143, "z" * 262144, "z" * 262143 + "'",
            "z" * 262142 + "'-", "z" * 262142 + "'t",
        ])

    @case("MLX-IO-001", "MLX-R2")
    def test_closed_stdin_fails_without_fabricated_output(self):
        for mode, name in native.STAGES.items():
            with self.subTest(mode=mode):
                result = subprocess.run([str(self.output / name)], capture_output=True,
                                        preexec_fn=lambda: os.close(0), timeout=5)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b"")
                self.assertIn(b"stdin read failed", result.stderr)

    @case("MLX-IO-002", "MLX-R2")
    def test_closed_stdout_cannot_report_success(self):
        for mode, name in native.STAGES.items():
            with self.subTest(mode=mode), tempfile.TemporaryFile() as stdin:
                stdin.write(b"return 42")
                stdin.seek(0)
                result = subprocess.run([str(self.output / name)], stdin=stdin,
                                        capture_output=True, preexec_fn=lambda: os.close(1),
                                        timeout=5)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b"")
                self.assertIn(b"stdout write failed", result.stderr)

    @case("MLX-IO-003", "MLX-R2")
    def test_interrupted_and_partial_io_obeys_syscall_contract(self):
        for scenario, expected in [("read_interrupt", "abc"), ("read_eof", ""),
                                   ("write_interrupt_partial", "abcdef"), ("write_empty", "")]:
            with self.subTest(scenario=scenario):
                self.assertEqual(native.execute([str(self.output / f"io-{scenario}")],
                                                "abcdefgh"), expected)

    @case("MLX-IO-004", "MLX-R2")
    def test_io_failure_after_retry_or_partial_output_is_not_success(self):
        for scenario, output, diagnostic in [
            ("read_error", b"", b"stdin read failed"),
            ("write_zero", b"", b"stdout write failed"),
            ("write_partial_error", b"ab", b"stdout write failed"),
        ]:
            with self.subTest(scenario=scenario):
                command = [str(self.output / f"io-{scenario}")]
                result = subprocess.run(command, input=b"abcdefgh", capture_output=True, timeout=5)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, output)
                self.assertIn(diagnostic, result.stderr)
                with self.assertRaisesRegex(AssertionError, "exited 2"):
                    native.execute(command, "abcdefgh")

    @case("MLX-IR-001", "MLX-R7")
    def test_ir_explicit_return_and_empty_goldens(self):
        header = "irprogram v=1\nfunction _start ret=03 next=0\nblock entry\n"
        for source, terminator in [("", "halt i:0"), ("return", "return -"),
                                   ("return 42", "return i:42"),
                                   ("return -9223372036854775808", "return i:-9223372036854775808"),
                                   ("return 9223372036854775807", "return i:9223372036854775807"),
                                   ("return it", "return i:0")]:
            with self.subTest(source=source):
                self.assertEqual(self.compare("ir", source), header + terminator + "\n")

    @case("MLX-IR-002", "MLX-R7")
    def test_ir_arithmetic_opcodes_and_types(self):
        for opcode, word in enumerate(["add", "subtract", "multiply", "divide"]):
            with self.subTest(word=word):
                expected = ("irprogram v=1\nfunction _start ret=03 next=1\nblock entry\n"
                            f"bin dest=0 op={opcode:02x} ty=01 lhs=i:6 rhs=i:2\nreturn r:0\n")
                self.assertEqual(self.compare("ir", f"{word} 6 2 return it"), expected)
        for opcode, word in enumerate(["negate"]):
            with self.subTest(word=word):
                expected = ("irprogram v=1\nfunction _start ret=03 next=1\nblock entry\n"
                            f"un dest=0 op={opcode:02x} ty=01 src=i:6\nreturn r:0\n")
                self.assertEqual(self.compare("ir", f"{word} 6 return it"), expected)
        self.corpus(["ir"], [f"add {n} 1 return it" for n in
                            ["-129", "-128", "127", "128", "32767", "32768",
                             "2147483647", "2147483648", "0xffffffffffffffff"]])

    @case("MLX-IR-003", "MLX-R7")
    def test_ir_implicit_results_missing_operands_and_return_order(self):
        self.corpus(["ir"], [
            "add 1 2 multiply it 3 subtract that 2 return it",
            "add it that return it", "add return it", "add 7 return it",
            "negate return it", "end", "end return it", "with", "to",
            "add 1 2 end return that", "add 1 2 3 return it",
            "return 1 return 2", "return 1 add 2 3", "return add 2 3",
            "add 1 2 return it add 3 4", "return 0 # tail\n",
        ])

    @case("MLX-IR-004", "MLX-R8")
    def test_ir_unsupported_constructs_fail_without_partial_dump(self):
        sources = [
            "global integer counter", "float counter", "global array 4 data",
            "if store 1 into missing return 2 end", "while print 1 return 3 end",
            "define f with float value return 1 end", 'inline "mov x0, #1"',
            "return unknown", 'return "hello"', "return register x0",
            "return argument 0", "add 1 into counter", "print 1", "load 1",
            "store 1 into counter", "else return 1 end", "compare 1",
            'add 1 2 "ignored beyond arity"', 'print "ignored operand"',
            "modulo 6 2", "not 1", "double counter",
        ]
        for source in sources:
            with self.subTest(source=source):
                # Prefix proves failure cannot leak an earlier valid IR dump.
                result = subprocess.run([str(self.output / native.STAGES["ir"])],
                                        input=("add 1 2 " + source).encode(),
                                        capture_output=True, timeout=5)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b"")
                self.assertRegex(result.stderr, b"unsupported construct in IR v1|invalid local memory construct|invalid control flow or function")

    @case("MLX-IR-005", "MLX-R8")
    def test_ir_instruction_capacity_boundary(self):
        samples = [("add " * count, count, count) for count in [4095, 4096]]
        samples += [("end " * count, count, 0) for count in [4095, 4096]]
        samples += [("add end " * 2047 + "add ", 4095, 2048),
                    ("add end " * 2048, 4096, 2048)]
        for source, count, vregs in samples:
            with self.subTest(count=count, vregs=vregs):
                dump = self.compare("ir", source + "return it")
                lines = dump.splitlines()
                self.assertEqual(sum(line.startswith("bin ") or line == "nop" for line in lines), count)
                self.assertEqual(lines[1], f"function _start ret=03 next={vregs}")
                self.assertEqual(lines[-1], f"return r:{vregs - 1}" if vregs else "return i:0")
        for source in [b"add " * 4097, b"end " * 4097, b"add end " * 2048 + b"end "]:
            with self.subTest(prefix=source[:12]), tempfile.TemporaryFile() as stdin:
                stdin.write(source)
                stdin.seek(0)
                result = subprocess.run([str(self.output / native.STAGES["ir"])],
                                        stdin=stdin, capture_output=True, timeout=5)
                self.assertEqual(result.returncode, 2)
                self.assertEqual(result.stdout, b"")
                self.assertIn(b"IR instruction capacity exceeded", result.stderr)

    @case("MLX-IR-006", "MLX-R9")
    def test_ir_register_structure_and_determinism(self):
        generator = random.Random(240915)
        for _ in range(20):
            statements = []
            for _ in range(20):
                op = generator.choice(["add", "subtract", "multiply", "divide"])
                lhs = generator.choice(["it", "that", str(generator.randrange(-100, 101))])
                statements.append(f"{op} {lhs} {generator.randrange(1, 20)}")
            source = " ".join(statements) + " return it"
            dump = self.compare("ir", source)
            self.assertEqual(native.execute([str(self.output / native.STAGES["ir"])], source), dump)
            lines = dump.splitlines()
            self.assertEqual(lines[:3], ["irprogram v=1", "function _start ret=03 next=20", "block entry"])
            defined = set()
            for line in lines[3:-1]:
                match = re.fullmatch(r"bin dest=(\d+) op=0[0-3] ty=0[0-8] lhs=([ir]:-?\d+) rhs=([ir]:-?\d+)", line)
                self.assertIsNotNone(match, line)
                dest = int(match[1])
                for operand in [match[2], match[3]]:
                    if operand.startswith("r:"):
                        self.assertIn(int(operand[2:]), defined)
                self.assertEqual(dest, len(defined))
                defined.add(dest)
            self.assertEqual(lines[-1], "return r:19")

    @case("MLX-IO-005", "MLX-R2")
    def test_closed_stderr_does_not_hide_or_loop_on_io_error(self):
        def close_input_and_diagnostics():
            os.close(0)
            os.close(2)

        def close_output_and_diagnostics():
            os.close(1)
            os.close(2)

        for mode, name in native.STAGES.items():
            for close_descriptors in [close_input_and_diagnostics, close_output_and_diagnostics]:
                with self.subTest(mode=mode, descriptors=close_descriptors.__name__):
                    with tempfile.TemporaryFile() as stdin:
                        stdin.write(b"return 42")
                        stdin.seek(0)
                        result = subprocess.run([str(self.output / name)], stdin=stdin,
                                                capture_output=True, preexec_fn=close_descriptors,
                                                timeout=5)
                    self.assertEqual(result.returncode, 2)
                    self.assertEqual(result.stdout, b"")
                    self.assertEqual(result.stderr, b"")

    @case("MLX-STRESS-001", "MLX-R2")
    def test_deterministic_mixed_token_corpus(self):
        generator = random.Random(81234)
        vocabulary = ["return", "store", "42", "-1", "0xFF", "1,234", "counter",
                      "into", "from", "end", "if", "while", "compare", '"text"',
                      '"# literal"', "array", "define", "register", "x0", "argument", "0"]
        for _ in range(30):
            source = " ".join(generator.choice(vocabulary) for _ in range(24))
            self.corpus(["raw", "parser", "typed"], [source])

    @case("MLX-STRESS-002", "MLX-R2")
    def test_long_input_and_nested_programs(self):
        self.corpus(["raw", "parser", "typed"], [
            "return 42\n" * 700,
            "if compare 1 1 " * 24 + "return 7 " + "end " * 24,
            'print "' + "a" * 4096 + '"',
        ])
        self.compare("morphology", "the happy dog runs quickly in the park " * 60)

    @case("MLX-STRESS-003", "MLX-R2")
    def test_hex_expansion_at_input_limit(self):
        sources = ["return " + fragment * ((262144 - 7) // len(fragment))
                   for fragment in ["0x1000000000000000g", "0x8000000000000000g"]]
        self.corpus(["raw", "parser", "typed"], sources)


class VerificationFailures(unittest.TestCase):
    @case("MLX-GATE-001", "MLX-R4")
    def test_missing_case_id_is_rejected(self):
        class Probe(unittest.TestCase):
            def test_sample(self):
                pass
        with self.assertRaisesRegex(ValueError, "Missing"):
            catalog(unittest.defaultTestLoader.loadTestsFromTestCase(Probe))

    @case("MLX-GATE-002", "MLX-R4")
    def test_duplicate_case_id_is_rejected(self):
        class Probe(unittest.TestCase):
            @case("MLX-PROBE-001", "MLX-R4")
            def test_first(self):
                pass
            @case("MLX-PROBE-001", "MLX-R4")
            def test_second(self):
                pass
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            catalog(unittest.defaultTestLoader.loadTestsFromTestCase(Probe))

    @case("MLX-GATE-003", "MLX-R4")
    def test_hidden_duplicate_definitions_are_rejected(self):
        source = "class Probe:\n def test_same(self): pass\n def test_same(self): pass\n"
        with self.assertRaisesRegex(ValueError, "Duplicate definition"):
            validate_source(source)

    @case("MLX-GATE-004", "MLX-R4")
    def test_zero_collected_tests_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "No tests"):
            catalog(unittest.TestSuite())

    @case("MLX-GATE-005", "MLX-R4")
    def test_wrong_output_is_rejected(self):
        with self.assertRaisesRegex(AssertionError, "Expected"):
            native.compare([sys.executable, "-c", "print('wrong')"],
                           [sys.executable, "-c", "print('right')"], "")

    @case("MLX-GATE-006", "MLX-R4")
    def test_nonzero_exit_is_rejected(self):
        with self.assertRaisesRegex(AssertionError, "exited 7"):
            native.execute([sys.executable, "-c", "raise SystemExit(7)"], "")

    @case("MLX-GATE-007", "MLX-R4")
    def test_timeout_is_rejected(self):
        with self.assertRaises(subprocess.TimeoutExpired):
            native.execute([sys.executable, "-c", "import time; time.sleep(2)"], "", timeout=0.05)

    @case("MLX-GATE-008", "MLX-R4")
    def test_missing_tool_is_rejected(self):
        with tempfile.TemporaryDirectory() as output, patch.object(native.shutil, "which", return_value=None):
            with self.assertRaisesRegex(RuntimeError, "Required tool"):
                native.build(Path(output))

    @case("MLX-GATE-009", "MLX-R4")
    def test_unexpected_diagnostic_is_rejected(self):
        with self.assertRaisesRegex(AssertionError, "Unexpected stderr"):
            native.execute([sys.executable, "-c", "import sys; print('warning', file=sys.stderr)"], "")

    @case("MLX-GATE-010", "MLX-R4")
    def test_import_failures_replace_stale_success_reports(self):
        for broken_source in ["def broken(:\n", "raise ImportError('missing dependency')\n"]:
            with self.subTest(source=broken_source), tempfile.TemporaryDirectory() as directory:
                root = Path(directory)
                scripts = root / "test"
                scripts.mkdir()
                (scripts / "verify.py").write_text((native.ROOT / "test/verify.py").read_text())
                (scripts / "case_catalog.py").write_text(broken_source)
                reports = root / "test-reports"
                reports.mkdir()
                report = reports / "native.json"
                report.write_text('{"status": "pass"}\n')
                result = subprocess.run([sys.executable, str(scripts / "verify.py")],
                                        cwd=root, capture_output=True, text=True, timeout=10, check=False)
                self.assertNotEqual(result.returncode, 0)
                evidence = json.loads(report.read_text())
                self.assertEqual(evidence["status"], "fail")
                self.assertIn("setup_error", evidence)

    @case("MLX-GATE-011", "MLX-R4")
    def test_toolchain_metadata_preserves_multicall_symlink_dispatch(self):
        # rustup-style launchers choose the requested tool from argv[0].
        # Execute real symlinks to a fixture dispatcher, not a subprocess mock.
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            dispatcher = root / "tool-proxy"
            dispatcher.write_text(
                "#!/bin/sh\n"
                'case "${0##*/}" in\n'
                '  as|ld|clang|rustc|rustfmt) printf "fixture-%s\\n" "${0##*/}" ;;\n'
                "  *) exit 64 ;;\n"
                "esac\n"
            )
            dispatcher.chmod(0o755)
            names = ["as", "ld", "clang", "rustc", "rustfmt"]
            for name in names:
                (root / name).symlink_to(dispatcher)
            with patch.object(native.shutil, "which", side_effect=lambda name: str(root / name)):
                try:
                    identity = native.toolchain_identity()
                except subprocess.CalledProcessError as error:
                    self.fail(f"Tool metadata bypassed the named launcher: {error}")
            for name in names:
                self.assertEqual(identity["tools"][name]["version"], "fixture-" + name)


def serial_output(statuses):
    parts = [f"[TEST] Running: case_{index}\n{status} (1 ticks)\n"
             for index, status in enumerate(statuses)]
    parts.append("[TEST] Summary:\n")
    for label, count in [("Total", len(statuses)), ("Passed", statuses.count("PASS")),
                         ("Failed", statuses.count("FAIL")), ("Skipped", statuses.count("SKIP"))]:
        parts.append(f"[TEST]   {label}: {count}\n")
    return "".join(parts)


class LegacyRunner(unittest.TestCase):
    def report_exit(self, output):
        with tempfile.TemporaryDirectory() as directory, contextlib.redirect_stdout(io.StringIO()):
            return legacy.generate_report(legacy.parse_results(output), "fixture", 0,
                                          Path(directory) / "report.json")

    @case("MLX-LEGACY-001", "MLX-R5")
    def test_serial_format_and_failure_status(self):
        self.assertEqual(self.report_exit(serial_output(["PASS", "PASS"])), 0)
        self.assertEqual(self.report_exit(serial_output(["PASS", "FAIL"])), 1)
        self.assertEqual(self.report_exit(serial_output(["SKIP"])), 1)

    @case("MLX-LEGACY-002", "MLX-R5")
    def test_empty_incomplete_and_forged_summary_fail(self):
        for output in ["", "[TEST] Running: never_finishes\n",
                       serial_output(["FAIL"]).replace("Failed: 1", "Failed: 0"),
                       serial_output([]), serial_output(["PASS"]).replace("case_0", "")]:
            with self.subTest(output=output):
                self.assertEqual(self.report_exit(output), 1)

    @case("MLX-LEGACY-003", "MLX-R5")
    def test_duplicate_case_names_fail(self):
        self.assertEqual(self.report_exit(serial_output(["PASS", "PASS"]).replace("case_1", "case_0")), 1)

    @case("MLX-LEGACY-007", "MLX-R5")
    def test_diagnostics_do_not_change_identity_or_completion(self):
        output = serial_output(["PASS", "PASS"])
        output = output.replace("case_0\n", "case_0\n[PERF] measured 1 tick: PASS\n")
        output = output.replace("case_1\n", "case_1\n[PERF] measured 2 ticks: PASS\n")
        self.assertEqual(self.report_exit(output), 0)
        self.assertEqual(self.report_exit(output.replace("case_1", "case_0")), 1)
        self.assertEqual(self.report_exit(output.replace("PASS (1 ticks)", "FAIL (code=1)")), 1)
        self.assertEqual(self.report_exit(output.replace("PASS (1 ticks)", "PASS (1 ticks)\nPASS (1 ticks)")), 1)

    def cli_fixture(self, statuses, code=0, relative_root=False):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            kernel = root / "jasterish-microkernel/aetheros-test.bin"
            kernel.parent.mkdir()
            kernel.write_bytes(b"runner fixture, not a bootable kernel")
            launcher = root / "emulators/scripts/launch.sh"
            launcher.parent.mkdir(parents=True)
            launcher.write_text(
                f"#!{sys.executable}\nimport os, sys\n"
                f"assert os.environ['KERNEL'] == {str(kernel.resolve())!r}\n"
                f"print({serial_output(statuses)!r})\nraise SystemExit({code})\n"
            )
            launcher.chmod(0o700)
            env = dict(os.environ, KERNEL="must-not-override-selected-kernel")
            return subprocess.run(
                [sys.executable, str(native.ROOT / "test/run_tests.py"), "--no-build",
                 "--aetheros-root", "." if relative_root else str(root),
                 "--report", str(root / "report.json")],
                cwd=root, capture_output=True, text=True, env=env, timeout=10, check=False,
            )

    @case("MLX-LEGACY-004", "MLX-R5")
    def test_real_cli_accepts_complete_serial_fixture(self):
        result = self.cli_fixture(["PASS"] * sum(legacy.CATEGORIES.values()))
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    @case("MLX-LEGACY-008", "MLX-R5")
    def test_real_cli_accepts_relative_external_root(self):
        result = self.cli_fixture(["PASS"] * sum(legacy.CATEGORIES.values()), relative_root=True)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    @case("MLX-LEGACY-005", "MLX-R5")
    def test_real_cli_rejects_child_failure_and_incomplete_suite(self):
        self.assertNotEqual(self.cli_fixture(["PASS"] * 46, code=9).returncode, 0)
        self.assertNotEqual(self.cli_fixture(["PASS"]).returncode, 0)

    @case("MLX-LEGACY-006", "MLX-R5")
    def test_missing_kernel_cannot_be_a_simulated_build_success(self):
        with tempfile.TemporaryDirectory() as directory, contextlib.redirect_stdout(io.StringIO()):
            self.assertFalse(legacy.build_test_kernel(Path(directory)))
            self.assertEqual(legacy.run_emulator("qemu", Path(directory), Path(directory) / "absent")[2], 127)


CLASSES = [NativeStages, VerificationFailures, LegacyRunner]
