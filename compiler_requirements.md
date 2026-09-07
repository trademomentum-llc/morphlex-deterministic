Request
cat > /mnt/agents/output/neurodios/swarm/TOKENIZER_TASK.md << 'EOF'
# TOKENIZER AGENT TASK

## Mission
Build a natural English tokenizer for Jasterish that converts English sentences into a token stream.

## First Principles
- Language is made of quarks: THING (exists), ACTION (changes), LINK (connects)
- Sentences are THING-ACTION-LINK-THING patterns
- No assembly syntax, no punctuation-heavy tokens
- Natural English: "Store five into the counter" not "store 5 into counter"

## Output
Write `/mnt/agents/output/neurodios/swarm/tokenizer.py`

## Requirements
1. Read English sentences ending with periods
2. Classify each word: NOUN, VERB, PREP, NUMBER, TYPE, CONDITION
3. Handle compound phrases: "is equal to", "is greater than", "is less than"
4. Ignore comments in parentheses: (this is a comment)
5. Output JSON token stream with line/column info

## Test Input
```
A counter is an integer.
Store five into the counter.
Add ten to the counter.
If the counter is equal to fifteen then halt.
```

## Expected Output Format
```json
[
  {"type": "DECL", "word": "A", "line": 1},
  {"type": "NOUN", "word": "counter", "line": 1},
  {"type": "VERB", "word": "is", "line": 1},
  {"type": "TYPE", "word": "integer", "line": 1},
  {"type": "VERB", "word": "Store", "line": 2},
  {"type": "NUMBER", "word": "five", "value": 5, "line": 2},
  {"type": "PREP", "word": "into", "line": 2},
  {"type": "NOUN", "word": "counter", "line": 2}
]
```
EOF

cat > /mnt/agents/output/neurodios/swarm/PARSER_TASK.md << 'EOF'
# PARSER AGENT TASK

## Mission
Build a parser that converts token streams into an Abstract Syntax Tree (AST).

## First Principles
- Tokens are quarks
- Quarks form sparks when they touch in valid patterns
- A spark is one machine-level operation

## Input
JSON token stream from tokenizer

## Output
Write `/mnt/agents/output/neurodios/swarm/parser.py`

## AST Node Types
- `Declare(name, type)` — variable declaration
- `Assign(dest, value)` — assignment
- `Op(op, left, right, dest)` — arithmetic operation
- `Compare(left, relation, right)` — comparison
- `If(condition, then_body, else_body)` — conditional
- `While(condition, body)` — loop
- `Call(name, args)` — function call
- `Return(value)` — return statement
- `Halt()` — stop execution

## Spark Patterns
```
DECL + NOUN + VERB("is") + TYPE → Declare(name, type)
VERB("Store") + NUMBER + PREP("into") + NOUN → Assign(NOUN, NUMBER)
VERB("Add") + NUMBER + PREP("to") + NOUN → Op("add", NUMBER, NOUN, NOUN)
CONDITION("If") + NOUN + VERB("is") + RELATION + NUMBER + CONDITION("then") + VERB("halt") → If(Compare(NOUN, RELATION, NUMBER), [Halt()], [])
```

## Test
Parse the tokenizer output and produce a valid AST.
EOF

cat > /mnt/agents/output/neurodios/swarm/CODEGEN_TASK.md << 'EOF'
# CODEGEN AGENT TASK

## Mission
Generate x86-64 machine code from AST nodes.

## First Principles
- Each AST node becomes one or more machine instructions
- Variables live in registers (simple model)
- Numbers are immediate values

## Input
AST from parser

## Output
Write `/mnt/agents/output/neurodios/swarm/codegen.py`

## Register Map
- `counter` → RBX
- `result` → RCX
- `output` → RDX
- `it` / accumulator → RAX

## Instruction Encoding
```
mov imm32, reg:  48 C7 C0+reg_id  imm32(little_endian)
add imm32, reg:  48 81 C0+reg_id  imm32(little_endian)
sub imm32, reg:  48 81 E8+reg_id  imm32(little_endian)
cmp reg, reg:    48 39 C0+src*8+dst
je rel32:        0F 84  rel32
jmp rel32:       E9     rel32
ret:             C3
hlt:             F4
```

## Test
Generate machine code for:
```
A counter is an integer.
Store five into the counter.
Add ten to the counter.
```

Expected: Valid x86-64 bytes that can be disassembled.
EOF

cat > /mnt/agents/output/neurodios/swarm/INTEGRATION_TASK.md << 'EOF'
# INTEGRATION AGENT TASK

## Mission
Wire tokenizer → parser → codegen into a working compiler pipeline.

## Output
Write `/mnt/agents/output/neurodios/swarm/compiler.py`

## Pipeline
1. Read `.jstr` file (English sentences)
2. Tokenize → JSON
3. Parse → AST
4. Codegen → x86-64 bytes
5. Wrap in ELF64 header
6. Write `.bin` file

## ELF64 Header (minimal)
- e_ident: ELFMAG + ELFCLASS64 + ELFDATA2LSB + EV_CURRENT + ELFOSABI_NONE
- e_type: ET_EXEC
- e_machine: EM_X86_64
- e_entry: 0x400000
- e_phoff: 64 (size of ELF header)
- e_shoff: 0 (no sections)
- e_flags: 0
- e_ehsize: 64
- e_phentsize: 56
- e_phnum: 1
- e_shentsize: 0
- e_shnum: 0
- e_shstrndx: 0

## Program Header
- p_type: PT_LOAD
- p_flags: PF_R | PF_X
- p_offset: 0
- p_vaddr: 0x400000
- p_paddr: 0x400000
- p_filesz: size of code
- p_memsz: size of code
- p_align: 0x1000

## Test
Compile a minimal program and verify it can be disassembled with objdump.
EOF

echo "Task specs created for swarm agents"