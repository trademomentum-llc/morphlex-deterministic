"""Structured compiler oracle: AST interpretation separate from IR/assembly.

The pinned Rust frontend supplies typed syntax. No production IR, code bytes, or
native output supplies expected behavior. Limits/semantics follow AMEND-006.
"""

import memory_support as mem

VALUE_OPS = {0, 1, 2, 3, 5, 6, 7, 8, 9, 10, 18, 33}


def required(statements):
    return any(node['kind'] in ('CF', 'FUNCDEF') or
               (node['kind'] == 'EXEC' and int(node['op'], 16) in (6, 7, 8, 9, 18)) or
               (node['kind'] == 'RET' and index + 1 < len(statements))
               for index, node in enumerate(statements))


def sections(node):
    return {child['kind']: child['children'] for child in node['children']
            if child['kind'] in ('COND', 'BODY', 'ELSE')}


class Function(mem.Program):
    def __init__(self, owner, name, params, body):
        super().__init__()
        self.owner, self.name, self.params, self.body = owner, name, params, body
        self.argc = len(params)
        self.next = self.argc
        self.objects = owner.objects
        self.local_start = len(self.objects)
        self.first = owner.record_count
        if self.argc > 6:
            raise ValueError('parameter limit')
        for index, param in enumerate(params):
            self.declare(dict(kind='DECL', name=param['name'], ty=param['ty'], scope='01', size='-'))
            self.append('store', object=len(self.objects)-1, ty=int(param['ty'], 16),
                        index='i:0', value=f'r:{index}')
        self.lower_list(body)
        self.append('return', value='i:0')
        if self.next > 4094:
            raise ValueError('temporary capacity')
        self.local_count = len(self.objects) - self.local_start

    def append(self, kind, **fields):
        if self.owner.record_count >= 4096:
            raise ValueError('IR capacity')
        super().append(kind, **fields)
        self.owner.record_count += 1

    def symbol(self, node, scalar=False):
        if node['kind'] != 'VAR' or node['scope'] not in ('01', '03'):
            raise ValueError('local name required')
        matches = [index for index in range(self.local_start, len(self.objects))
                   if self.objects[index]['name'] == node['name']]
        if not matches or (scalar and self.objects[matches[0]]['count'] != 1):
            raise ValueError('unknown name or nonscalar value')
        return matches[0]

    def value(self, node):
        if node is not None:
            if node['kind'] == 'REG':
                return 'a:0'
            if node['kind'] == 'ARG':
                index = int(node['value'])
                if not 0 <= index < self.argc:
                    raise ValueError('argument index')
                return f'r:{index}'
        return super().value(node)

    def declare(self, node):
        ty = int(node['ty'][:2], 16)
        count = int(node['size']) if node['size'] != '-' else 1
        if ty == 9:
            count, ty = int(node['ty'][3:-1]), 4
        if (node['scope'] not in ('01', '03') or ty not in mem.WIDTH or count < 1
                or len(self.objects) >= 256
                or any(obj['name'] == node['name'] for obj in self.objects[self.local_start:])):
            raise ValueError('invalid declaration')
        width = mem.WIDTH[ty]
        offset = (self.memory + width - 1) // width * width
        self.memory = offset + width * count
        if self.memory > 65536:
            raise ValueError('memory capacity')
        self.append('local', id=len(self.objects), ty=ty, count=count, offset=offset)
        self.objects.append(dict(name=node['name'], ty=ty, count=count, offset=offset))

    def lower_list(self, statements, depth=0):
        for node in statements:
            kind = node['kind']
            if kind == 'FUNCDEF':
                if self.name != '_start' or depth:
                    raise ValueError('nested definition')
            elif kind == 'DECL':
                self.declare(node)
            elif kind == 'RET':
                self.append('return', value=self.value(node['children'][0] if node['children'] else None))
            elif kind == 'NOP':
                self.append('nop')
            elif kind == 'CF':
                if depth >= 64:
                    raise ValueError('structural depth')
                flow = int(node['kind_value'], 16) if 'kind_value' in node else int(node['flow'], 16)
                groups = sections(node)
                cond, body, otherwise = groups.get('COND', []), groups.get('BODY', []), groups.get('ELSE', [])
                if flow == 0:
                    if cond or otherwise:
                        raise ValueError('sequence shape')
                    self.lower_list(body, depth+1)
                    continue
                if flow not in (2, 3) or (flow == 3 and otherwise):
                    raise ValueError('control shape')
                if len(cond) != 1 or cond[0]['kind'] != 'EXEC' or int(cond[0]['op'], 16) not in VALUE_OPS:
                    raise ValueError('condition must produce a value')
                first = self.owner.record_count
                self.lower_list(cond, depth+1)
                branch = len(self.records)
                self.append('branchz', cond='a:0', target=0)
                self.lower_list(body, depth+1)
                jump = len(self.records)
                self.append('jump', target=first if flow == 3 else 0)
                self.records[branch]['target'] = self.owner.record_count
                if flow == 2:
                    self.lower_list(otherwise, depth+1)
                    self.records[jump]['target'] = self.owner.record_count
            elif kind == 'EXEC':
                op, operands = int(node['op'], 16), node['children']
                if op in (6, 7, 8, 9):
                    if len(operands) != 2:
                        raise ValueError('comparison arity')
                    left, right = self.value(operands[0]), self.value(operands[1])
                    self.last = self.result('cmp', op=op-6, ty=0, lhs=left, rhs=right)
                elif op == 18:
                    if not operands or operands[0]['kind'] != 'VAR':
                        raise ValueError('call target')
                    name = operands[0]['name']
                    if name not in self.owner.signatures or name == '_start':
                        raise ValueError('unknown function')
                    identity, params, _ = self.owner.signatures[name]
                    if len(operands)-1 != len(params):
                        raise ValueError('call arity')
                    args = [self.value(value) for value in operands[1:]]
                    self.last = self.result('call', function=identity, argc=len(args), args=args)
                else:
                    # Arithmetic validation also accepts original incoming arguments.
                    if op in (0, 1, 2, 3, 5):
                        for value in operands:
                            if value['kind'] == 'ARG':
                                self.value(value)
                            elif value['kind'] not in ('IMM', 'REG'):
                                self.symbol(value, scalar=True)
                        left = self.value(operands[0] if operands else None)
                        if op == 5:
                            self.last = self.result('un', op=0, ty=int(node['ret'][:2], 16), src=left)
                        else:
                            right = self.value(operands[1] if len(operands)>1 else None)
                            self.last = self.result('bin', op=op, ty=int(node['ret'][:2], 16), lhs=left, rhs=right)
                    elif op in (10, 11, 33):
                        self.lower_memory(op, operands)
                    else:
                        raise ValueError('unsupported operation')
                if op in VALUE_OPS:
                    self.append('acc', value=self.last)
            else:
                raise ValueError('unsupported statement')


class Program:
    def __init__(self, statements):
        self.statements = statements
        self.signatures = {'_start': (0, [], statements)}
        for node in statements:
            if node['kind'] == 'FUNCDEF':
                name = node['name']
                params = [value for value in node['children'] if value['kind'] == 'PARAM']
                if name in self.signatures or len(self.signatures) >= 64 or len(params) > 6:
                    raise ValueError('function definition')
                self.signatures[name] = (len(self.signatures), params, sections(node).get('BODY', []))
        self.objects, self.record_count, self.functions = [], 0, []
        for name, (_, params, body) in self.signatures.items():
            self.functions.append(Function(self, name, params, body))

    def dump(self):
        lines = ['irprogram v=3']
        for identity, fn in enumerate(self.functions):
            lines += [f'function id={identity} name={fn.name} args={fn.argc} next={fn.next} '
                      f'locals={fn.local_count} memory={fn.memory}', 'block entry']
            for index, row in enumerate(fn.records, fn.first):
                line = f"n={index} {row['kind']}"
                for key, value in row.items():
                    if key == 'kind':
                        continue
                    if row['kind'] == 'return':
                        line += ' ' + value
                    else:
                        rendered = (f'{value:02x}' if key in ('ty', 'op') else
                                    ','.join(value) if key == 'args' else str(value))
                        line += f' {key}={rendered}'
                lines.append(line)
        return '\n'.join(lines) + '\n'

    def evaluate(self):
        return Interpreter(self).call(0, [], 0) & mem.MASK


class Returned(Exception):
    def __init__(self, value):
        self.value = value


class Interpreter:
    """Execute syntax with recursive calls/regions; does not execute lowered IR."""
    def __init__(self, program):
        self.program, self.steps = program, 0

    def call(self, identity, arguments, depth):
        if depth >= 64:
            raise ArithmeticError('call depth')
        fn = self.program.functions[identity]
        frame = Frame(self, fn, arguments, depth)
        try:
            frame.statements(fn.body)
        except Returned as returned:
            return returned.value
        return 0


class Frame:
    def __init__(self, interpreter, function, arguments, depth):
        self.interpreter, self.function = interpreter, function
        self.arguments, self.depth, self.acc = arguments, depth, 0
        self.base = 0x100000000 - depth * 0x20000
        self.memory = bytearray(function.memory)
        objects = function.objects[function.local_start:function.local_start+function.local_count]
        self.objects = {obj['name']: obj for obj in objects}
        for param, value in zip(function.params, arguments):
            obj = self.objects[param['name']]
            self.store(obj['offset'], obj['ty'], value)

    def load(self, offset, ty):
        width = mem.WIDTH[ty]
        value = int.from_bytes(self.memory[offset:offset+width], 'little', signed=ty in (1,2,3,4))
        return int(value != 0) if ty == 0 else value

    def store(self, offset, ty, value):
        width = mem.WIDTH[ty]
        if ty == 0:
            value = int(value != 0)
        self.memory[offset:offset+width] = (value % (1 << (8*width))).to_bytes(width, 'little')

    def value(self, node):
        if node is None:
            return 0
        kind = node['kind']
        if kind == 'IMM':
            return int(node['value'])
        if kind == 'REG':
            return self.acc
        if kind == 'ARG':
            return self.arguments[int(node['value'])]
        obj = self.objects[node['name']]
        return self.load(obj['offset'], obj['ty'])

    def statements(self, nodes):
        for node in nodes:
            self.interpreter.steps += 1
            if self.interpreter.steps > 100000:
                raise TimeoutError('oracle execution step budget')
            kind = node['kind']
            if kind == 'RET':
                raise Returned(self.value(node['children'][0] if node['children'] else None))
            if kind == 'CF':
                groups = sections(node)
                flow = int(node['flow'], 16)
                if flow == 0:
                    self.statements(groups.get('BODY', []))
                elif flow == 2:
                    self.statements(groups['COND'])
                    self.statements(groups.get('BODY' if self.acc else 'ELSE', []))
                else:
                    while True:
                        self.statements(groups['COND'])
                        if not self.acc:
                            break
                        self.statements(groups.get('BODY', []))
            elif kind == 'EXEC':
                self.execute(int(node['op'], 16), node['children'])

    def execute(self, op, args):
        if op == 18:
            identity = self.interpreter.program.signatures[args[0]['name']][0]
            arguments = [self.value(arg) for arg in args[1:]]
            self.acc = self.interpreter.call(identity, arguments, self.depth+1)
        elif op in (10,11,33):
            self.memory_operation(op, args)
        else:
            lhs = self.value(args[0] if args else None)
            rhs = self.value(args[1] if len(args)>1 else None)
            if op in (6,7,8,9):
                self.acc = int((lhs != rhs, lhs == rhs, lhs < rhs, lhs > rhs)[op-6])
            elif op == 3:
                if rhs == 0 or (lhs == -2**63 and rhs == -1):
                    raise ArithmeticError('division')
                self.acc = abs(lhs)//abs(rhs) * (-1 if (lhs<0) != (rhs<0) else 1)
            else:
                self.acc = mem.signed({0: lhs+rhs, 1: lhs-rhs, 2: lhs*rhs, 5: -lhs}[op])

    def memory_operation(self, op, args):
        indirect = ((op == 10 and len(args)>1 and args[1].get('mode') == '03') or
                    (op == 11 and len(args)>2 and args[2].get('mode') == '03'))
        value = None
        if indirect:
            ty = mem.TYPE[args[0]['name']]
            address_arg = args[1 if op == 10 else 2]
            pointer = self.value(address_arg['children'][0]) & mem.MASK
            tail = args[2 if op == 10 else 3:]
            if op == 11:
                value = self.value(args[1])
        else:
            address_arg = args[1 if op == 11 else 0]
            if address_arg['kind'] == 'ADDR':
                address_arg = address_arg['children'][0]
            obj = self.objects[address_arg['name']]
            ty = obj['ty']
            tail = args[2 if op == 11 else 1:]
            if op == 11:
                value = self.value(args[0])
        index = self.value(tail[0]['children'][0]) if tail else 0
        width = mem.WIDTH[ty]
        if indirect:
            displacement = index * width
            address = pointer + displacement
            offset = address - self.base
            if (index < 0 or displacement > mem.MASK or address > mem.MASK or
                    offset < 0 or offset + width > len(self.memory)):
                raise ArithmeticError('memory bounds')
        else:
            if not 0 <= index < obj['count']:
                raise ArithmeticError('memory bounds')
            offset = obj['offset'] + index * width
        if op == 11:
            self.store(offset, ty, value)
        elif op == 33:
            self.acc = self.base + offset
        else:
            self.acc = self.load(offset, ty)


def assembly(target, program):
    return '\n'.join(mem.assembly(target, fn, structured=True, function_id=index)
                     for index, fn in enumerate(program.functions))


def emit_record(lines, load, arm, index, row):
    """Structured instructions; old arithmetic/memory remain in shared oracle."""
    kind = row['kind']
    if kind not in ('cmp','branchz','jump','return','call','acc'):
        return False
    if kind == 'call':
        registers = [f'x{i}' for i in range(6)] if arm else ['rdi','rsi','rdx','rcx','r8','r9']
        for arg, register in zip(row['args'], registers):
            load(arg, register)
        lines += (['ldr x8, [sp, #8]', 'add x8, x8, #1', f"bl Lfunction{row['function']}", 'mov x9, x0'] if arm else
                  ['movq 8(%rsp), %r10', 'addq $1, %r10', f"callq Lfunction{row['function']}"])
    elif kind == 'cmp':
        load(row['lhs'], 'x9' if arm else 'rax'); load(row['rhs'], 'x10' if arm else 'rcx')
        if arm:
            lines += ['cmp x9, x10', 'cset x9, '+['ne','eq','lt','gt'][row['op']]]
        else:
            lines += ['cmpq %rcx, %rax', ['setne','sete','setl','setg'][row['op']]+' %al', 'movzbq %al, %rax']
    elif kind in ('branchz','jump'):
        if kind == 'branchz':
            load(row['cond'], 'x9' if arm else 'rax')
            lines += [f'cbnz x9, Lskip{index}'] if arm else ['testq %rax, %rax', f'jne Lskip{index}']
        if arm:
            lines.append(f"b Lrecord{row['target']}")
        else:
            # Fixed near branch width; assembler independently resolves labels.
            lines += ['.byte 0xe9', f".long Lrecord{row['target']} - . - 4"]
        if kind == 'branchz':
            lines.append(f'Lskip{index}:')
        return True
    else:
        load(row['value'], 'x9' if arm else 'rax')
        if kind == 'return':
            lines += ['mov x0, x9', 'mov sp, x29', 'ldp x29, x30, [sp], #16', 'ret'] if arm else ['leave','ret']
        else:
            lines += ['str x9, [sp]'] if arm else ['movq %rax, (%rsp)']
        return True
    lines.append(f"str x9, [sp, #{16 + row['dest']*8}]" if arm else f"movq %rax, {16 + row['dest']*8}(%rsp)")
    return True
