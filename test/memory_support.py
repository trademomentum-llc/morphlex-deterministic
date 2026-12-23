"""AMEND-005 oracle: pinned Rust typed AST, byte-array semantics and assembly.

The pinned upstream memory IR predates this bounded profile. It is deliberately
not used as the lowering or width oracle. No native compiler output is parsed
here to derive expectations.
"""

from dataclasses import dataclass, field
import re

import native_support as native

WIDTH = {0: 1, 1: 1, 2: 2, 3: 4, 4: 8, 7: 2}
TYPE = {"boolean": 0, "byte": 1, "short": 2, "integer": 3, "long": 4, "char": 7}
MASK = 2**64 - 1


def signed(value):
    return (value + 2**63) % 2**64 - 2**63


def typed_statements(output, source):
    text = native.execute([str(output / "reference-oracle"), "typed"], source,
                          allowed_stderr_prefix="Parse warning: ")
    statements = []
    stack = [(-1, {"children": statements})]
    for line in text.splitlines()[1:]:
        indent = len(line) - len(line.lstrip())
        parts = line.split()
        if not parts:
            continue
        if parts[0] in ('T', 'O'):
            node = {"kind": parts[1], "children": []}
            fields = parts[2:]
        else:
            node = {"kind": parts[0], "children": []}
            fields = parts[1:]
        for part in fields:
            if "=" in part:
                key, value = part.split("=", 1)
                node["flow" if key == "kind" else key] = value
            else:
                node["value"] = part
        while stack[-1][0] >= indent:
            stack.pop()
        stack[-1][1]["children"].append(node)
        stack.append((indent, node))
    return statements


@dataclass
class Program:
    objects: list = field(default_factory=list)
    records: list = field(default_factory=list)
    next: int = 0
    memory: int = 0
    last: str = "i:0"
    term: str = "halt i:0"
    extended: bool = False

    def append(self, kind, **fields):
        if len(self.records) >= 4096:
            raise ValueError("IR capacity")
        self.records.append(dict(kind=kind, **fields))

    def result(self, kind, **fields):
        dest = self.next
        self.append(kind, dest=dest, **fields)
        self.next += 1
        return f"r:{dest}"

    def symbol(self, node, scalar=False):
        if node["kind"] != "VAR" or node["scope"] not in ("01", "03"):
            raise ValueError("local name required")
        found = [i for i, obj in enumerate(self.objects) if obj['name'] == node['name']]
        if not found or (scalar and self.objects[found[0]]["count"] != 1):
            raise ValueError("unknown name or nonscalar value")
        return found[0]

    def value(self, node):
        if node is None:
            return "i:0"
        if node['kind'] == 'IMM':
            return "i:" + node['value']
        if node['kind'] == 'REG':
            return self.last
        obj = self.symbol(node, scalar=True)
        return self.result("load", object=obj, ty=self.objects[obj]['ty'], index="i:0")

    @staticmethod
    def addressed(node, mode):
        if node['kind'] != 'ADDR' or int(node['mode'], 16) != mode:
            raise ValueError("address mode")
        return node['children'][0]

    def lower(self, statements):
        for stmt in statements:
            kind, operands = stmt['kind'], stmt['children']
            if kind == 'DECL':
                self.extended = True
                ty = int(stmt['ty'][:2], 16)
                count = int(stmt['size']) if stmt['size'] != '-' else 1
                if ty == 9:
                    count, ty = int(re.search(r'\[(\d+)\]', stmt['ty'])[1]), 4
                if (stmt['scope'] not in ('01', '03') or ty not in WIDTH or count < 1
                        or len(self.objects) >= 256
                        or any(obj['name'] == stmt['name'] for obj in self.objects)):
                    raise ValueError("invalid declaration")
                width = WIDTH[ty]
                offset = (self.memory + width - 1) // width * width
                self.memory = offset + count * width
                if self.memory > 65536:
                    raise ValueError("memory capacity")
                self.append('local', id=len(self.objects), ty=ty, count=count, offset=offset)
                self.objects.append(dict(name=stmt['name'], ty=ty, count=count, offset=offset))
            elif kind == 'NOP':
                self.append('nop')
            elif kind == 'RET':
                self.term = 'return ' + (self.value(operands[0]) if operands else '-')
            elif kind == 'EXEC':
                op = int(stmt['op'], 16)
                if op in (0, 1, 2, 3, 5):
                    for operand in operands:
                        if operand['kind'] not in ('IMM', 'REG'):
                            self.symbol(operand, scalar=True)
                    lhs = self.value(operands[0] if operands else None)
                    if op == 5:
                        result = self.result('un', op=0, ty=int(stmt['ret'][:2], 16), src=lhs)
                    else:
                        rhs = self.value(operands[1] if len(operands) > 1 else None)
                        result = self.result('bin', op=op, ty=int(stmt['ret'][:2], 16), lhs=lhs, rhs=rhs)
                    self.last = result
                elif op in (10, 11, 33):
                    self.extended = True
                    self.lower_memory(op, operands)
                else:
                    raise ValueError("unsupported operation")
            else:
                raise ValueError("unsupported statement")
        return self

    def lower_memory(self, op, args):
        if not args:
            raise ValueError('missing operands')
        indirect = ((op == 10 and len(args) >= 2 and args[1].get('mode') == '03')
                    or (op == 11 and len(args) >= 3 and args[2].get('mode') == '03'))
        value_node = None
        if indirect:
            if args[0]['kind'] != 'VAR' or args[0]['name'] not in TYPE:
                raise ValueError('explicit type required')
            ty = TYPE[args[0]['name']]
            base_node = self.addressed(args[1 if op == 10 else 2], 3)
            tail = args[2 if op == 10 else 3:]
            if op == 11:
                value_node = args[1]
        else:
            if op == 11:
                if len(args) < 2:
                    raise ValueError('missing destination')
                value_node, base_node, tail = args[0], self.addressed(args[1], 0), args[2:]
            else:
                base_node, tail = args[0], args[1:]
                if op == 10 and base_node['kind'] == 'ADDR':
                    base_node = self.addressed(base_node, 1)
            obj = self.symbol(base_node)
            ty = self.objects[obj]['ty']
        if len(tail) > 1:
            raise ValueError('extra operand')
        index_node = self.addressed(tail[0], 2) if tail else None
        value = self.value(value_node)
        base = self.value(base_node) if indirect else obj
        index = self.value(index_node)
        if not indirect and index.startswith('i:'):
            if not 0 <= int(index[2:]) < self.objects[obj]['count']:
                raise ValueError('constant index bounds')
        if indirect:
            if op == 11:
                self.append('pstore', value=value, ty=ty, pointer=base, index=index)
            else:
                self.last = self.result('pload', ty=ty, pointer=base, index=index)
        elif op == 11:
            self.append('store', object=base, ty=ty, index=index, value=value)
        else:
            self.last = self.result('load' if op == 10 else 'address', object=base, ty=ty, index=index)

    def dump(self):
        header = f"irprogram v={2 if self.extended else 1}\nfunction _start ret=03 next={self.next}"
        if self.extended:
            header += f" locals={len(self.objects)} memory={self.memory}"
        lines = [header, 'block entry']
        for row in self.records:
            line = row['kind']
            for key, value in row.items():
                if key != 'kind':
                    line += f" {key}=" + (f"{value:02x}" if key in ('ty', 'op') else str(value))
            lines.append(line)
        return '\n'.join(lines + [self.term, ''])

    def evaluate(self):
        # Deliberately model bytes, truncation and signed decoding instead of
        # mirroring register-level encodings. Base is symbolic, not an OS address.
        base = 0x100000000
        memory, regs = bytearray(self.memory), {}

        def value(text):
            return int(text[2:]) if text[0] == 'i' else regs[int(text[2:])]

        for row in self.records:
            kind = row['kind']
            if kind in ('local', 'nop'):
                continue
            if kind in ('bin', 'un'):
                lhs = value(row.get('src', row.get('lhs')))
                if kind == 'un':
                    result = -lhs
                else:
                    rhs, op = value(row['rhs']), row['op']
                    if op == 3:
                        if rhs == 0 or (lhs == -2**63 and rhs == -1):
                            raise ArithmeticError('division')
                        result = abs(lhs) // abs(rhs) * (-1 if (lhs < 0) != (rhs < 0) else 1)
                    else:
                        result = (lhs + rhs, lhs - rhs, lhs * rhs)[op]
            else:
                width, index = WIDTH[row['ty']], value(row['index']) & MASK
                if kind in ('pload', 'pstore'):
                    pointer = value(row['pointer']) & MASK
                    address = pointer + index * width
                    offset = address - base
                    if (index >= 2**63 or index * width > MASK or address > MASK
                            or offset < 0 or offset + width > self.memory):
                        raise ArithmeticError('memory bounds')
                else:
                    obj = self.objects[row['object']]
                    if index >= obj['count']:
                        raise ArithmeticError('memory bounds')
                    offset = obj['offset'] + index * width
                if kind == 'address':
                    result = base + offset
                elif kind in ('load', 'pload'):
                    result = int.from_bytes(memory[offset:offset + width], 'little',
                                            signed=row['ty'] in (1, 2, 3, 4))
                    if row['ty'] == 0:
                        result = int(result != 0)
                else:
                    number = value(row['value'])
                    if row['ty'] == 0:
                        number = int(number != 0)
                    memory[offset:offset + width] = (number % (1 << (8 * width))).to_bytes(width, 'little')
                    continue
            regs[row['dest']] = signed(result)
        term = self.term.split()[1]
        return (0 if term == '-' else value(term)) & MASK


def reference(output, source):
    statements = typed_statements(output, source)
    import flow_support
    return flow_support.Program(statements) if flow_support.required(statements) else Program().lower(statements)


def assembly(target, program, structured=False, function_id=0):
    """Symbolic instructions assembled independently by the platform assembler."""
    if hasattr(program, 'functions'):
        import flow_support
        return flow_support.assembly(target, program)
    arm = target == 'arm64'
    bias = 16 if structured else 0
    spill = (program.next * 8 + bias + 15) // 16 * 16
    local = (program.memory + 15) // 16 * 16
    frame = spill + local
    lines = (["stp x29, x30, [sp, #-16]!", "mov x29, sp",
              f"sub sp, sp, #{frame >> 12}, lsl #12", f"sub sp, sp, #{frame & 4095}"]
             if arm else ["pushq %rbp", "movq %rsp, %rbp", f"subq ${frame}, %rsp"])

    def load(operand, register):
        number = int(operand[2:])
        if operand[0] in ('r', 'a'):
            offset = 0 if operand[0] == 'a' else number * 8 + bias
            lines.append(f"ldr {register}, [sp, #{offset}]" if arm
                         else f"movq {offset}(%rsp), %{register}")
        elif arm:
            for shift in (0, 16, 32, 48):
                lines.append(f"{'movz' if shift == 0 else 'movk'} {register}, "
                             f"#{((number & MASK) >> shift) & 65535}, lsl #{shift}")
        else:
            lines.append(f"movabsq ${number}, %{register}")

    def constant(number, register):
        load(f'i:{number}', register)

    if structured:
        lines.insert(0, f'Lfunction{function_id}:')
        if arm:
            if function_id == 0:
                lines.append('movz x8, #0')
            else:
                lines += ['cmp x8, #64', f'b.lo Ldepth{function_id}', 'brk #0', f'Ldepth{function_id}:']
            lines += ['str xzr, [sp]', 'str x8, [sp, #8]']
            lines += [f'str x{i}, [sp, #{16 + 8*i}]' for i in range(program.argc)]
        else:
            if function_id == 0:
                lines.append('xorq %r10, %r10')
            else:
                lines += ['cmpq $64, %r10', f'jb Ldepth{function_id}', 'ud2', f'Ldepth{function_id}:']
            lines += ['movq $0, (%rsp)', 'movq %r10, 8(%rsp)']
            lines += [f'movq %{reg}, {16 + 8*i}(%rsp)' for i, reg in enumerate(
                ('rdi', 'rsi', 'rdx', 'rcx', 'r8', 'r9')[:program.argc])]
    if local:
        if arm:
            constant(local // 16, 'x10'); constant(spill, 'x9')
            lines += ['add x9, sp, x9', f'Lzero{function_id}:', 'stp xzr, xzr, [x9], #16',
                      'subs x10, x10, #1', f'b.ne Lzero{function_id}']
        else:
            constant(local // 8, 'rcx')
            lines += [f'leaq {spill}(%rsp), %rdi', 'xorq %rax, %rax', 'cld', 'rep stosq']
    for idx, row in enumerate(program.records):
        if structured:
            idx += program.first
            lines.append(f'Lrecord{idx}:')
            import flow_support
            if flow_support.emit_record(lines, load, arm, idx, row):
                continue
        kind = row['kind']
        if kind == 'local':
            continue
        if kind == 'nop':
            lines.append('nop'); continue
        if kind in ('bin', 'un'):
            load(row.get('src', row.get('lhs')), 'x9' if arm else 'rax')
            op = row['op']
            if kind == 'un':
                lines.append('neg x9, x9' if arm else 'negq %rax')
            else:
                load(row['rhs'], 'x10' if arm else 'rcx')
                if op != 3:
                    lines.append((['add', 'sub', 'mul'][op] + ' x9, x9, x10') if arm
                                 else (['addq', 'subq', 'imulq'][op] + ' %rcx, %rax'))
                elif arm:
                    lines += [f'cbnz x10, Ln{idx}', 'brk #0', f'Ln{idx}:',
                              'mov x11, #0x8000000000000000', 'cmp x9, x11',
                              f'b.ne Ld{idx}', 'cmn x10, #1', f'b.ne Ld{idx}',
                              'brk #0', f'Ld{idx}:', 'sdiv x9, x9, x10']
                else:
                    lines += ['cqto', 'idivq %rcx']
        else:
            width, ty = WIDTH[row['ty']], row['ty']
            shift = width.bit_length() - 1
            indirect = kind in ('pload', 'pstore')
            if indirect and program.memory < width:
                lines.append('brk #0' if arm else 'ud2')
                continue
            if indirect:
                load(row['pointer'], 'x9' if arm else 'rax')
            load(row['index'], 'x10' if arm else 'rcx')
            if indirect:
                if arm:
                    constant(spill, 'x12'); constant(max(0, program.memory - width), 'x11')
                    constant(min(2**63, 2**64 // width), 'x13'); constant(shift, 'x14')
                    lines += ['add x12, sp, x12', 'cmp x10, x13', f'b.hs Lt{idx}',
                              'lsl x10, x10, x14', 'adds x9, x9, x10', f'b.cs Lt{idx}',
                              'cmp x9, x12', f'b.lo Lt{idx}', 'sub x10, x9, x12',
                              'cmp x10, x11', f'b.ls Lok{idx}', f'Lt{idx}:', 'brk #0', f'Lok{idx}:']
                else:
                    constant(signed(min(2**63, 2**64 // width)), 'rdx')
                    lines += ['cmpq %rdx, %rcx', f'jb Lbound{idx}', 'ud2', f'Lbound{idx}:',
                              f'shlq ${shift}, %rcx',
                              'addq %rcx, %rax', f'jnc Ladd{idx}', 'ud2', f'Ladd{idx}:',
                              f'leaq {spill}(%rsp), %rcx']
                    constant(max(0, program.memory - width), 'rdx')
                    lines += ['cmpq %rcx, %rax', f'jb Lt{idx}', 'movq %rax, %rdi',
                              'subq %rcx, %rdi', 'cmpq %rdx, %rdi', f'jbe Lok{idx}',
                              f'Lt{idx}:', 'ud2', f'Lok{idx}:']
            else:
                obj = program.objects[row['object']]
                if arm:
                    constant(obj['count'], 'x11'); constant(spill + obj['offset'], 'x9')
                    constant(shift, 'x14')
                    lines += ['cmp x10, x11', f'b.lo Lok{idx}', 'brk #0', f'Lok{idx}:',
                              'lsl x10, x10, x14', 'add x9, sp, x9', 'add x9, x9, x10']
                else:
                    constant(obj['count'], 'rdx')
                    lines += ['cmpq %rdx, %rcx', f'jb Lok{idx}', 'ud2', f'Lok{idx}:',
                              f'shlq ${shift}, %rcx',
                              f"leaq {spill + obj['offset']}(%rsp), %rax", 'addq %rcx, %rax']
            if kind in ('store', 'pstore'):
                load(row['value'], 'x15' if arm else 'rcx')
                if ty == 0:
                    lines += (['cmp x15, #0', 'cset x15, ne', 'strb w15, [x9]'] if arm
                              else ['testq %rcx, %rcx', 'setne %cl', 'movb %cl, (%rax)'])
                elif arm:
                    lines.append({1: 'strb w15', 2: 'strh w15', 4: 'str w15', 8: 'str x15'}[width] + ', [x9]')
                else:
                    lines.append({1: 'movb %cl', 2: 'movw %cx', 4: 'movl %ecx', 8: 'movq %rcx'}[width] + ', (%rax)')
                continue
            if kind != 'address':
                if ty == 0:
                    lines += (['ldrb w9, [x9]', 'cmp x9, #0', 'cset x9, ne'] if arm
                              else ['movzbq (%rax), %rax', 'testq %rax, %rax', 'setne %al'])
                elif arm:
                    lines.append({1: 'ldrsb x9', 2: 'ldrsh x9', 3: 'ldrsw x9', 4: 'ldr x9', 7: 'ldrh w9'}[ty] + ', [x9]')
                else:
                    lines.append({1: 'movsbq', 2: 'movswq', 3: 'movslq', 4: 'movq', 7: 'movzwq'}[ty] + ' (%rax), %rax')
        lines.append(f"str x9, [sp, #{row['dest'] * 8 + bias}]" if arm
                     else f"movq %rax, {row['dest'] * 8 + bias}(%rsp)")
    if structured:
        return '\n'.join(lines)
    term = program.term.split()[1]
    load('i:0' if term == '-' else term, 'x0' if arm else 'rax')
    lines += ['mov sp, x29', 'ldp x29, x30, [sp], #16', 'ret'] if arm else ['leave', 'ret']
    return '\n'.join(lines)
