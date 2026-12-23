"""Structured execution and native function ABI acceptance through real callers."""
from pathlib import Path
import random
import signal
import subprocess
import tempfile
import unittest

from case_catalog import case
import cli_support as cli
import codegen_support as cg
import flow_support as flow
import memory_support as mem
import native_support as native
import package_support as pkg

FACTORIAL = ('define factorial with long n if less n 2 return 1 end '
             'subtract n 1 call factorial it multiply n it return it end ')
COUNTDOWN = ('define descend with long n if less n 1 return 7 end '
             'subtract n 1 call descend it return it end ')


class ControlFlow(unittest.TestCase):
    output = None
    comparisons = 0
    ir_comparisons = 0
    executions = 0
    cli_executions = 0

    def check_program(self, source, expected=None, trap=None, repeat=False):
        program = mem.reference(self.output, source)
        self.assertIsInstance(program, flow.Program)
        if trap:
            with self.assertRaisesRegex(ArithmeticError, trap):
                program.evaluate()
        else:
            result = program.evaluate()
            if expected is not None:
                self.assertEqual(result, expected & mem.MASK)
        dump = native.execute([str(self.output / 'jstar_ir_arm64')], source)
        self.assertEqual(dump, program.dump(), source[:300])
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
                    oracle = cg.assemble(directory, target, flow.assembly(target, program))
                    self.assertEqual(compiled.stdout, oracle, 'independent assembler mismatch')
                    type(self).comparisons += 1
                    if target == 'arm64':
                        ran = cg.run_arm64(directory, compiled.stdout)
                        self.assertEqual(ran.returncode, -signal.SIGTRAP if trap else 0, ran.stderr)
                    else:
                        ran, log = cg.run_x86_64(directory, self.output, compiled.stdout)
                        self.assertEqual(ran.returncode, 0 if trap else 33, ran.stderr)
                        if trap:
                            self.assertRegex(log, r'v=00|new 0x0(?:\s|$)' if trap == 'division' else r'v=06|new 0x6(?:\s|$)')
                    self.assertEqual(ran.stdout, b'' if trap else result.to_bytes(8, 'little'))
                    self.assertEqual(ran.stderr, b'')
                    type(self).executions += 1
        return program

    def reject(self, source):
        with self.assertRaises(ValueError):
            mem.reference(self.output, source)
        for stage in ('ir','code_arm64','code_x86_64','macho','elf'):
            with self.subTest(stage=stage, source=source[:160]), tempfile.TemporaryFile() as stdin:
                stdin.write(source.encode()); stdin.seek(0)
                ran = subprocess.run([str(self.output / native.STAGES[stage])], stdin=stdin,
                                     capture_output=True, timeout=10)
                self.assertEqual((ran.returncode, ran.stdout), (2, b''))
                self.assertRegex(ran.stderr, b'error: (invalid control flow or function|invalid local memory construct|IR instruction capacity exceeded|unsupported construct)')

    @case('MLX-FLOW-001', 'MLX-R30')
    def test_signed_comparisons_boolean_results_and_full_width_edges(self):
        for name, operator in [('compare',lambda a,b:a!=b),('equal',lambda a,b:a==b),
                               ('less',lambda a,b:a<b),('greater',lambda a,b:a>b)]:
            for left,right in [(-1,0),(0,-1),(7,7),(-2**63,2**63-1),(2**63-1,-2**63)]:
                self.check_program(f'{name} {left} {right} return it', int(operator(left,right)))
        self.check_program('byte item store 255 into item less item 0 return it', 1)

    @case('MLX-FLOW-002', 'MLX-R30')
    def test_branches_choose_side_effects_and_runtime_implicit_result(self):
        for source,result in [
            ('if equal 1 1 add 40 2 else divide 1 0 end return it',42),
            ('if equal 1 2 divide 1 0 else add 40 2 end return it',42),
            ('if equal 1 1 end return it',1),
            ('if equal 1 2 end return it',0),
            ('add 8 9 if add it -17 return 4 else return 5 end',5),
            ('integer value if greater 2 1 store 7 into value else store 9 into value end return value',7),
            ('integer value if less 2 1 store 7 into value else store 9 into value end return value',9),
            ('if equal 1 1 if compare 0 0 return 9 else add 6 7 end else return 8 end return it',13),
        ]:
            self.check_program(source,result)

    @case('MLX-FLOW-003', 'MLX-R30')
    def test_while_loops_recheck_conditions_and_memory(self):
        self.check_program('long index long total while less index 10 add index 1 store it into index add total index store it into total end return total',55)
        self.check_program('while equal 0 1 divide 1 0 end return it',0)
        self.check_program('integer outer integer inner integer total while less outer 3 store 0 into inner while less inner 4 add total 1 store it into total add inner 1 store it into inner end add outer 1 store it into outer end return total',12)
        self.check_program('byte buffer 8 long index while less index 8 store index into buffer at index add index 1 store it into index end load buffer at 7 return it',7)
        self.check_program('integer index while less index 5 add index 1 store it into index end return it',0)

    @case('MLX-FLOW-004', 'MLX-R30')
    def test_for_desugaring_sequences_and_exclusive_limits(self):
        self.check_program('integer total for idx from 0 to 7 add total idx store it into total end return total',21)
        self.check_program('integer total for idx from -2 to 3 add total idx store it into total end return total',0)
        self.check_program('for idx from 5 to 2 divide 1 0 end return idx',5)
        self.check_program('and integer total for idx from 0 to 3 add total 1 store it into total end return total end',3)

    @case('MLX-FLOW-005', 'MLX-R29')
    def test_immediate_returns_skip_work_and_exit_nested_regions(self):
        for source,result in [('return 1 return 2',1),('return 42 divide 1 0',42),
                              ('return divide 1 0',0),
                              ('while equal 1 1 if less 0 1 return 42 end divide 1 0 end return 7',42),
                              ('for idx from 0 to 5 if equal idx 2 return idx end end return 9',2),
                              ('define choose with long value if greater value 0 return 42 end return 7 end call choose 1 return it',42)]:
            self.check_program(source,result)
        self.reject('return 42 call unknown')
        self.reject('return 42 print 1')

    @case('MLX-FLOW-006', 'MLX-R31')
    def test_forward_calls_zero_and_six_arguments(self):
        self.check_program('call answer return it define answer return 42 end',42)
        self.check_program('define empty end call empty return it',0)
        source=('define six with long alpha with long beta with long gamma with long delta with long epsilon with long zeta '
                'multiply alpha 100000 add it beta multiply it 10 add it gamma multiply it 10 add it delta multiply it 10 add it epsilon multiply it 10 add it zeta return it end '
                'call six 1 2 3 4 5 6 return it')
        self.check_program(source,1000023456)
        self.check_program('define forward with long value call later value return it end define later with long value return value end call forward 9223372036854775807 return it',2**63-1)
        self.check_program('define zero return it end add 9 8 call zero return it',0)

    @case('MLX-FLOW-007', 'MLX-R31')
    def test_recursive_and_mutually_recursive_functions(self):
        self.check_program(FACTORIAL+'call factorial 6 return it',720)
        self.check_program(FACTORIAL+'call factorial 20 return it',2432902008176640000)
        source=('define even with long n if equal n 0 return 1 end subtract n 1 call odd it return it end '
                'define odd with long n if equal n 0 return 0 end subtract n 1 call even it return it end ')
        self.check_program(source+'call even 18 return it',1)
        self.check_program(source+'call even 17 return it',0)

    @case('MLX-FLOW-008', 'MLX-R31')
    def test_parameter_widths_original_arguments_and_frame_isolation(self):
        for ty,value,result in [('boolean',-1,1),('byte',255,-1),('short',65535,-1),
                                ('integer',4294967295,-1),('long',-2**63,-2**63),('char',-1,65535)]:
            self.check_program(f'define identity with {ty} value return value end call identity {value} return it',result)
            self.check_program(f'define original with {ty} value store 7 into value return argument 0 end call original {value} return it',value)
        self.check_program('integer item define other a integer item return item end store 7 into item call other add item it return it',7)
        self.check_program('define first a byte item store 9 into item return item end define second a byte item return item end call first call second return it',0)
        self.check_program('define view with long pointer load byte through pointer return it end byte item addressof item call view it return it',trap='memory bounds')

    @case('MLX-FLOW-009', 'MLX-R32')
    def test_call_depth_boundary_and_large_recursive_frames(self):
        self.check_program(COUNTDOWN+'call descend 62 return it',7)
        self.check_program(COUNTDOWN+'call descend 63 return it',trap='call depth')
        source=('define large with long n a byte buffer 65536 if less n 1 load buffer at 65535 return it end '
                'store 42 into buffer at 65535 subtract n 1 call large it return it end call large 62 return it')
        # The parameter also occupies local bytes, so use a buffer that fits the
        # documented per-function arena exactly after its 8-byte parameter.
        self.check_program(source.replace('65536','65528').replace('65535','65527'),0)

    @case('MLX-FLOW-010', 'MLX-R32')
    def test_function_symbols_signatures_and_invalid_control_shapes(self):
        for source in ['define f end define F end','define _start end',
                       'call missing','call _start','define f return 1 end call f 2',
                       'define f with long value return value end call f',
                       'define f with long value with byte value return value end',
                       'define f with float value return 0 end',
                       'define f with long alpha long beta long gamma long delta long epsilon long zeta long eta return 0 end',
                       'define f with long value return argument 1 end call f 1',
                       'return argument 0','define outer define inner end end',
                       'if equal 1 1 define hidden end end',
                       'if end','if return 1 end','while store 1 into missing end',
                       'while equal 1 0 else return 1 end','else return 1 end',
                       'compare 1','equal 1 2 3','less 1 2 missing',
                       'define f a integer secret return secret end return secret']:
            self.reject(source)

    @case('MLX-FLOW-011', 'MLX-R32')
    def test_function_and_structural_depth_capacities(self):
        definitions=' '.join(f'define fn{i} return {i} end' for i in range(63))
        self.check_program(definitions+' call fn62 return it',62)
        self.reject(definitions+' define extra end')
        self.check_program('if equal 1 1 '*64+'return 42 '+'end '*64,42)
        self.reject('if equal 1 1 '*65+'return 42 '+'end '*65)

    @case('MLX-FLOW-012', 'MLX-R32')
    def test_record_and_cross_function_local_capacities(self):
        self.check_program('compare 1 0 '*2047+'return it',1)
        self.reject('compare 1 0 '*2048+'return it')
        body=' '.join('byte item'+str(i) for i in range(128))+' return item127 '
        self.check_program('define first '+body+'end define second '+body+'end call first call second return it',0)
        self.reject('define first '+body+'end define second '+body+'end define third byte extra end')

    @case('MLX-FLOW-013', 'MLX-R33')
    def test_long_branch_displacements_and_repeatable_nested_programs(self):
        padding='add it 1 '*200
        self.check_program('if equal 0 1 '+padding+'else return 42 end',42,repeat=True)
        self.check_program('integer idx while less idx 2 '+padding+'add idx 1 store it into idx end return idx',2)
        rng=random.Random(2026121506)
        for _ in range(6):
            source='define twice with long value multiply value 2 return it end integer total '
            for _ in range(12):
                left,right=rng.randrange(-20,20),rng.randrange(-20,20)
                source+=f'if less {left} {right} call twice {left} else call twice {right} end add total it store it into total '
            self.check_program(source+'return total',repeat=True)

    @case('MLX-FLOW-014', 'MLX-R34')
    def test_cli_both_targets_examples_and_atomic_rejection(self):
        sources=[(native.ROOT/'examples/control-flow.jstr').read_text(),FACTORIAL+'call factorial 6 return it']
        with tempfile.TemporaryDirectory(dir=self.output) as temporary:
            directory=Path(temporary);src=directory/'input.jstr';dest=directory/'program'
            for source in sources:
                src.write_text(source);program=mem.reference(self.output,source)
                for target,container in cli.TARGETS.items():
                    result=cli.build(self.output,directory,src,dest,target)
                    self.assertEqual((result.returncode,result.stdout,result.stderr),(0,b'',b''))
                    image=dest.read_bytes()
                    body=cg.assemble(directory,pkg.TARGETS[container],flow.assembly(pkg.TARGETS[container],program))
                    getattr(pkg,container)(image,body,(self.output/(container+'-startup.bin')).read_bytes())
                    if container=='macho':
                        ran=pkg.run_macho(directory,image)
                        self.assertEqual((ran.returncode,ran.stdout,ran.stderr),(program.evaluate()&255,b'',b''))
                    else:
                        ran,_=pkg.run_elf(directory,image)
                        self.assertEqual((ran.returncode,ran.stdout,ran.stderr),(33,(program.evaluate()&255).to_bytes(8,'little'),b''))
                    type(self).cli_executions+=1
                    again=cli.build(self.output,directory,src,dest,target)
                    self.assertEqual(again.returncode,0,again.stderr);self.assertEqual(dest.read_bytes(),image)
            for source in ['call missing','define f end call f 1','if return 1 end']:
                src.write_text(source);dest.write_bytes(b'previous program')
                for target in cli.TARGETS:
                    failed=cli.build(self.output,directory,src,dest,target)
                    self.assertEqual((failed.returncode,failed.stdout),(2,b''))
                    self.assertEqual(dest.read_bytes(),b'previous program')
                    self.assertEqual(list(directory.glob('.jasterish-*.tmp')),[])

    @case('MLX-FLOW-015', 'MLX-R29')
    def test_unselected_calls_and_faults_remain_unexecuted(self):
        recursive='define recurse call recurse return it end '
        self.check_program(recursive+'if equal 1 0 call recurse else return 42 end',42)
        self.check_program(recursive+'return 42 call recurse',42)
        self.check_program('if equal 1 1 divide 1 0 else return 42 end',trap='division')

    @case('MLX-FLOW-016', 'MLX-R34')
    def test_explicit_control_ir_golden(self):
        program=self.check_program('if less 1 2 return 7 else return 9 end',7)
        self.assertEqual(program.dump(),'''irprogram v=3
function id=0 name=_start args=0 next=1 locals=0 memory=0
block entry
n=0 cmp dest=0 op=02 ty=00 lhs=i:1 rhs=i:2
n=1 acc value=r:0
n=2 branchz cond=a:0 target=5
n=3 return i:7
n=4 jump target=6
n=5 return i:9
n=6 return i:0
''')
