"""Local memory contracts through IR, real CPUs/emulation, and the public CLI."""

from pathlib import Path
import random
import signal
import subprocess
import tempfile
import unittest

from case_catalog import case
import cli_support as cli
import codegen_support as cg
import memory_support as mem
import native_support as native
import package_support as pkg


class Memory(unittest.TestCase):
    output = None
    ir_comparisons = 0
    comparisons = 0
    executions = 0
    cli_executions = 0

    def check_program(self, source, expected=None, trap=False, repeat=False, execute=True):
        program = mem.reference(self.output, source)
        if trap:
            with self.assertRaises(ArithmeticError):
                program.evaluate()
        else:
            calculated = program.evaluate()
            if expected is not None:
                self.assertEqual(calculated, expected & mem.MASK, source)
        actual = native.execute([str(self.output / native.STAGES['ir'])], source)
        self.assertEqual(actual, program.dump(), source)
        type(self).ir_comparisons += 1
        for target in cg.TARGETS:
            with self.subTest(target=target, source=source[:180]):
                compiled = cg.emit(self.output, target, source)
                self.assertEqual((compiled.returncode, compiled.stderr), (0, b''))
                if repeat:
                    again = cg.emit(self.output, target, source)
                    self.assertEqual((again.returncode, again.stdout, again.stderr), (0, compiled.stdout, b''))
                with tempfile.TemporaryDirectory(dir=self.output) as temporary:
                    directory = Path(temporary)
                    expected_code = cg.assemble(directory, target, mem.assembly(target, program))
                    self.assertEqual(compiled.stdout, expected_code, 'independent assembler mismatch')
                    type(self).comparisons += 1
                    if not execute:
                        continue
                    if target == 'arm64':
                        ran = cg.run_arm64(directory, compiled.stdout)
                        self.assertEqual(ran.returncode, -signal.SIGTRAP if trap else 0, ran.stderr)
                    else:
                        ran, log = cg.run_x86_64(directory, self.output, compiled.stdout)
                        self.assertEqual(ran.returncode, 0 if trap else 33, ran.stderr)
                        if trap:
                            self.assertRegex(log, r'v=06|new 0x6(?:\s|$)')
                    self.assertEqual(ran.stdout, b'' if trap else calculated.to_bytes(8, 'little'))
                    self.assertEqual(ran.stderr, b'')
                    type(self).executions += 1
        return program

    def reject(self, source):
        with self.assertRaises(ValueError):
            mem.reference(self.output, source)
        for stage in ('ir', 'code_arm64', 'code_x86_64', 'macho', 'elf'):
            with self.subTest(stage=stage, source=source[:160]):
                with tempfile.TemporaryFile() as stdin:
                    stdin.write(source.encode()); stdin.seek(0)
                    ran = subprocess.run([str(self.output / native.STAGES[stage])], stdin=stdin,
                                         capture_output=True, timeout=10)
                self.assertEqual((ran.returncode, ran.stdout), (2, b''))
                self.assertRegex(ran.stderr, b'error: (invalid local memory construct|IR instruction capacity exceeded|unsupported construct|invalid control flow or function)')

    @case('MLX-MEM-001', 'MLX-R25')
    def test_zero_initialized_scalars_buffers_and_layout(self):
        for ty in ('boolean', 'byte', 'short', 'integer', 'long', 'char'):
            self.check_program(f'{ty} item return item', 0)
            self.check_program(f'{ty} buffer 3 load from buffer at 2 return it', 0)
        program = self.check_program('byte first short second integer third long fourth char fifth return fifth', 0)
        self.assertEqual([obj['offset'] for obj in program.objects], [0, 2, 4, 8, 16])
        self.assertEqual(program.memory, 18)
        self.check_program('array 3 buffer store -7 into buffer at 2 load from buffer at 2 return it', -7)
        self.check_program('integer Counter store 42 into counter return Counter', 42)

    @case('MLX-MEM-002', 'MLX-R26')
    def test_widths_signedness_truncation_and_adjacent_elements(self):
        for ty, value, expected in [('byte', 127, 127), ('byte', 128, -128), ('byte', 255, -1),
                                    ('short', 32768, -32768), ('short', 65535, -1),
                                    ('integer', 2147483648, -2147483648),
                                    ('integer', 4294967295, -1), ('char', -1, 65535),
                                    ('long', -9223372036854775808, -9223372036854775808),
                                    ('boolean', 0, 0), ('boolean', -2, 1)]:
            self.check_program(f'{ty} buffer 2 store {value} into buffer at 0 load from buffer at 0 return it', expected)
            self.check_program(f'{ty} buffer 2 store -1 into buffer at 1 store {value} into buffer at 0 load from buffer at 1 return it',
                               1 if ty == 'boolean' else 65535 if ty == 'char' else -1)
        self.check_program('byte b store 256 into b return b', 0)
        self.check_program('short b store 65536 into b return b', 0)
        self.check_program('integer b store 4294967296 into b return b', 0)

    @case('MLX-MEM-003', 'MLX-R26')
    def test_scalar_values_implicit_result_and_return_capture(self):
        cases = [
            ('integer counter store 7 into counter add counter 2 store it into counter multiply counter counter return it', 81),
            ('integer counter store 7 into counter return counter store 9 into counter', 7),
            ('integer counter add 4 5 store 1 into counter return it', 9),
            ('add 4 5 end integer counter return it', 9),
            ('integer counter store it into counter return counter', 0),
            ('integer counter store 4 into counter negate counter return it', -4),
            ('integer counter add counter counter return it', 0),
            ('integer counter add 1 2 counter return it', 3),
            ('integer counter store 3 into counter return counter return 8', 3),
        ]
        for source, expected in cases:
            self.check_program(source, expected)

    @case('MLX-MEM-004', 'MLX-R26')
    def test_dynamic_indices_and_bounds_traps(self):
        for index in (0, 3):
            self.check_program(f'integer idx store {index} into idx short buffer 4 store 42 into buffer at idx load from buffer at idx return it', 42)
        for index in (-1, 4, 9223372036854775807):
            prefix = f'integer buffer 4 long idx store {index} into idx '
            for action in ('load from buffer at idx', 'store 2 into buffer at idx', 'addressof buffer at idx'):
                self.check_program(prefix + action + ' return it', trap=True)
        for index in (-1, 4):
            self.reject(f'byte buffer 4 load from buffer at {index}')
            self.reject(f'byte buffer 4 store 2 into buffer at {index}')
            self.reject(f'byte buffer 4 addressof buffer at {index}')

    @case('MLX-MEM-005', 'MLX-R27')
    def test_pointer_roundtrip_aliasing_and_unaligned_access(self):
        for ty, expected in [('boolean', 1), ('byte', -1), ('short', -1), ('integer', -1), ('long', -1), ('char', 65535)]:
            self.check_program(f'byte buffer 16 long pointer addressof buffer store it into pointer store {ty} -1 through pointer at 1 load {ty} through pointer at 1 return it', expected)
        self.check_program('long cell addressof cell store long 0x1122334455667788 through it load byte through it at 1 return it', 119)
        self.check_program('byte buffer 16 addressof buffer add it 1 store long 42 through it load long through it return it', 42)
        self.check_program('boolean flag addressof flag store byte 128 through it load from flag return it', 1)
        self.check_program('byte first long second addressof first store byte 7 through it at 1 load byte through it at 1 return it', 7)
        self.check_program('byte first byte second addressof first store byte 42 through it at 1 return second', 42)
        self.check_program('byte buffer 4 long pointer addressof buffer at 3 store it into pointer addressof buffer subtract pointer it return it', 3)

    @case('MLX-MEM-006', 'MLX-R27')
    def test_pointer_null_overflow_arena_end_and_negative_index_traps(self):
        cases = ['load byte through 0 return it',
                 'byte buffer 16 load byte through 0 return it',
                 'byte buffer 16 load byte through -1 at 1 return it',
                 'byte buffer 16 addressof buffer load byte through it at -1 return it',
                 'byte buffer 16 addressof buffer load long through it at 2 return it',
                 'byte buffer 16 addressof buffer add it 9 load long through it return it',
                 'byte buffer 16 addressof buffer subtract it 1 load byte through it return it',
                 'byte buffer 1 addressof buffer load short through it return it',
                 'byte buffer 16 addressof buffer add it 16 store byte 1 through it return 0']
        for source in cases:
            self.check_program(source, trap=True)
        self.check_program('byte buffer 16 addressof buffer add it 8 store long 42 through it load long through it return it', 42)

    @case('MLX-MEM-007', 'MLX-R25')
    def test_symbols_types_sizes_and_operand_rejection(self):
        for source in ['integer one integer One', 'return missing integer missing',
                       'float value', 'double value', 'global integer value', 'this integer value',
                       'byte buffer 0', 'byte buffer -1', 'byte buffer 65537',
                       'long buffer 8193', 'array 0 buffer', 'byte buffer 65535 short tail',
                       'integer buffer 2 return buffer', 'integer buffer 2 add buffer 1',
                       'load missing', 'store 1 into missing', 'addressof missing',
                       'integer item load item 1', 'integer item store 1 into item with 1',
                       'integer item addressof 1', 'load integer through missing',
                       'integer item store byte 1 into item', 'load float through 0',
                       'integer item load from item at 0 at 1',
                       'integer item add 1 2 missing', 'integer item return from item']:
            self.reject(source)

    @case('MLX-MEM-008', 'MLX-R25')
    def test_exact_object_memory_and_ir_capacities(self):
        names = ['item' + str(index) for index in range(256)]
        self.check_program(' '.join('byte ' + name for name in names) + ' return item255', 0)
        self.reject(' '.join('byte ' + name for name in names) + ' byte extra')
        self.check_program('byte buffer 65536 store 42 into buffer at 65535 load from buffer at 65535 return it', 42)
        self.check_program('long buffer 8192 store 42 into buffer at 8191 load from buffer at 8191 return it', 42)
        # One declaration plus 4095 loads: both the record limit and largest
        # spill+local frame. Poisoned execution checks the last byte is zero.
        self.check_program('byte buffer 65536 ' + 'load buffer at 65535 ' * 4095 + 'return it', 0)
        self.reject('byte buffer ' + 'load buffer ' * 4096)
        self.reject('integer item ' + 'add item 1 ' * 2048)

    @case('MLX-MEM-009', 'MLX-R28')
    def test_seeded_memory_programs_are_deterministic(self):
        rng = random.Random(2026121505)
        for ty in ('byte', 'short', 'integer', 'long', 'char', 'boolean'):
            source = f'{ty} buffer 8 long total '
            for _ in range(12):
                index, number = rng.randrange(8), rng.randrange(-2**40, 2**40)
                source += f'store {number} into buffer at {index} load from buffer at {index} add total it store it into total '
            source += 'return total'
            self.check_program(source, repeat=True)

    @case('MLX-MEM-010', 'MLX-R28')
    def test_cli_containers_execution_repeatability_and_failure_preservation(self):
        sources = ['integer counter store 40 into counter add counter 2 return it',
                   'byte buffer 4 long pointer addressof buffer store it into pointer store byte 255 through pointer at 2 load byte through pointer at 2 return it',
                   (native.ROOT / 'examples/memory.jstr').read_text()]
        with tempfile.TemporaryDirectory(dir=self.output) as temporary:
            directory = Path(temporary)
            source_path, destination = directory / 'source.jstr', directory / 'program'
            for source in sources:
                source_path.write_text(source)
                program = mem.reference(self.output, source)
                for target, container in cli.TARGETS.items():
                    with self.subTest(target=target):
                        built = cli.build(self.output, directory, source_path, destination, target)
                        self.assertEqual((built.returncode, built.stdout, built.stderr), (0, b'', b''))
                        image = destination.read_bytes()
                        body = cg.assemble(directory, pkg.TARGETS[container], mem.assembly(pkg.TARGETS[container], program))
                        getattr(pkg, container)(image, body, (self.output / (container + '-startup.bin')).read_bytes())
                        if container == 'macho':
                            ran = pkg.run_macho(directory, image)
                            self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (program.evaluate() & 255, b'', b''))
                        else:
                            ran, _ = pkg.run_elf(directory, image)
                            self.assertEqual((ran.returncode, ran.stdout, ran.stderr), (33, (program.evaluate() & 255).to_bytes(8, 'little'), b''))
                        type(self).cli_executions += 1
                        again = cli.build(self.output, directory, source_path, destination, target)
                        self.assertEqual(again.returncode, 0, again.stderr)
                        self.assertEqual(destination.read_bytes(), image)
            for source in ('byte buffer 4 load from buffer at 4', 'integer x integer X', 'byte buffer 65537'):
                source_path.write_text(source)
                destination.write_bytes(b'previous image')
                for target in cli.TARGETS:
                    failed = cli.build(self.output, directory, source_path, destination, target)
                    self.assertEqual((failed.returncode, failed.stdout), (2, b''))
                    self.assertEqual(destination.read_bytes(), b'previous image')
                    self.assertEqual(list(directory.glob('.jasterish-*.tmp')), [])

    @case('MLX-MEM-011', 'MLX-R27')
    def test_indirect_effective_address_scaling_and_overflow_contract(self):
        # These expected results follow from the final access address, not from
        # an index-vs-arena shortcut. Both failed against the pre-review compiler.
        self.check_program('long cell addressof cell subtract it 8 load long through it at 1 return it', 0)
        self.check_program('byte buffer 16 addressof buffer subtract it 16 load byte through it at 16 return it', 0)
        for ty, width in [('boolean', 1), ('byte', 1), ('short', 2), ('integer', 4), ('long', 8), ('char', 2)]:
            self.check_program(f'byte buffer 8 addressof buffer subtract it {width * 10} store {ty} 42 through it at 10 load {ty} through it at 10 return it', 1 if ty == 'boolean' else 42)
        # Prevent multiplication from wrapping huge indices back into the arena.
        for ty, index in [('short', -9223372036854775808), ('integer', 4611686018427387904), ('long', 2305843009213693952)]:
            self.check_program(f'byte buffer 16 addressof buffer load {ty} through it at {index} return it', trap=True)
