// ===============================================================================
// JStar Phases 6-8 -- Raw Tokenizer + Token Map + Recursive Descent Parser
// ARM64 (Apple Silicon, macOS)
// ===============================================================================
// Port of jstar/mod.rs::tokenize_jstar_raw + jstar/token_map.rs::resolve +
// jstar/parser.rs::parse, raw mode (parse(&lemmas,&lemmas,&vectors) =>
// original == lemma for every token).
//
// Output: canonical AST dump -- one node per line, indent = 2 spaces per depth:
//   program
//     S EXEC op=0b
//       O IMM 42
//       O ADDR mode=00
//         O VAR name=result scope=01 mods=-
//
// Line grammar (bit-exact contract with the parser_ref.py oracle):
//   program
//   S EXEC op=<hh>                    operands nested below
//   S DECL scope=<hh> ty=<hh> size=<dec|-> name=<raw>
//   S CF kind=<hh>                    COND section only when kindin{02,03}
//   COND / BODY / ELSE                section markers; '-' = empty condition
//   S RET | S RET -                   operand nested below
//   S FUNCDEF name=<raw> ret=08       PARAM lines + BODY
//   PARAM name=<raw> ty=<hh>
//   S INLINEASM <raw>
//   S NOP
//   O VAR name=<raw> scope=<hh> mods=-    (modifiers only arise from TypeModifier
//   O IMM <dec>                            tokens -- unreachable in raw mode)
//   O REG <hh>
//   O PHYSREG <raw>
//   O ARG <dec>
//   O STR <raw>
//   O ADDR mode=<hh>                  target nested below
//
// Raw-mode proofs (verified against token_map.rs::resolve + tokenize_jstar_raw):
//   * resolve() only yields TypeModifier/ExecModifier from POS_ADJECTIVE/
//     POS_ADVERB. Raw mode synthesizes POS_NOUN/POS_LITERAL/POS_STRING only,
//     so those categories are unreachable. The glob/local quirk and the
//     TypeModifier operand arm of parser.rs are therefore dead code in raw
//     mode and are omitted; parse_statement's `_` catch-all NOP dispatch is
//     preserved and covers them identically.
//   * String segments resolve through the same keyword table (a string whose
//     text hashes to a keyword hash becomes that keyword's category -- e.g.
//     "end" inside quotes is BlockEnd, not a string literal).
//
// Error model: parser.rs uses Result + drop-partial-AST recovery. Here output
// is streamed, so catch sites (program/body loops) snapshot the output cursor
// and depth before parse_statement and restore both on error, then skip one
// token -- identical observable behavior.
//
// Hash: FNV-1a 32-bit as BLAKE3-truncated-i32 stand-in (documented deviation;
// keyword table precomputed with the same hash, lookups consistent).
//
// AAPCS64. macOS BSD syscalls: read=3, write=4, exit=1 via x16 + svc #0x80.
// Resource guards (mirror Rust heap OOM abort): token array / lemma pool /
// output buffer exhaustion -> exit(2). Input limited to 256 KiB (one read).
// ===============================================================================

// --- POS discriminants (types.rs / token_map.rs) ---
.equ POS_NOUN,          0
.equ POS_LITERAL,       10
.equ POS_STRING,        11

// --- TokenCategory discriminants (token_map.rs declaration order) ---
.equ CAT_OPERATION,     0
.equ CAT_DATA,          1
.equ CAT_TYPEMOD,       2
.equ CAT_EXECMOD,       3
.equ CAT_ADDRESSING,    4
.equ CAT_SCOPE,         5
.equ CAT_CONTROLFLOW,   6
.equ CAT_REGISTER,      7
.equ CAT_LITERAL,       8
.equ CAT_FUNCTIONDEF,   9
.equ CAT_BLOCKEND,      10
.equ CAT_INLINEASM,     11
.equ CAT_PHYSREG,       12
.equ CAT_IGNORED,       13

// --- JStarInstruction discriminants used by the parser ---
.equ INS_ADD,           0
.equ INS_LESS,          8
.equ INS_STORE,         11
.equ INS_CALL,          18
.equ INS_RETURN,        19
.equ INS_HALT,          35
.equ INS_NOP,           36

// --- FlowKind / AddrMode / ScopeKind / JStarType discriminants ---
.equ FLOW_SEQUENCE,     0
.equ FLOW_BRANCH,       1
.equ FLOW_CONDITIONAL,  2
.equ FLOW_LOOP,         3
.equ FLOW_FORLOOP,      4

.equ ADDR_INTO,         0
.equ ADDR_BY,           4

.equ SCOPE_GLOBAL,      0
.equ SCOPE_LOCAL,       1

.equ TYPE_BOOLEAN,      0
.equ TYPE_INT,          3
.equ TYPE_VOID,         8
.equ TYPE_ARRAY,        9

// --- Sizes ---
.equ INPUT_BUF_SIZE,    262144
// Hex-to-decimal expansion is less than 2x, including an i64 minus sign.
.equ TOKEN_BUF_SIZE,    (2 * INPUT_BUF_SIZE) // transform scratch (one token)
.equ TOK_REC_SIZE,      40              // 5 qwords: pos,cat,sub,lemma_ptr,lemma_len
.equ TOK_ARRAY_SIZE,    6291456         // 157286 tokens max (>= input/2)
.equ POOL_SIZE,         524288          // lemma string pool
.equ OUT_SIZE,          33554432        // 32 MiB dump buffer

// Token record field offsets
.equ T_POS,             0
.equ T_CAT,             8
.equ T_SUB,             16
.equ T_LEM,             24
.equ T_LEMLEN,          32

// ===============================================================================
// Data
// ===============================================================================
.section __DATA,__data

// Keyword hash table: FNV-1a(keyword) -> (category, sub), sorted by hash.
// 85 entries * 6 bytes [.word hash][.byte cat][.byte sub].
// Mirrors token_map.rs KEYWORD_TABLE (hashes recomputed with FNV stand-in).
.align 2
keyword_table:
    .word 0x0a377624    // result
    .byte 1, 0
    .word 0x0b069958    // false
    .byte 8, 0
    .word 0x0c4afe69    // with
    .byte 4, 4
    .word 0x0dc628ce    // while
    .byte 6, 3
    .word 0x16378a88    // print
    .byte 0, 25
    .word 0x184b0014    // move
    .byte 0, 12
    .word 0x1bd670a0    // number
    .byte 1, 0
    .word 0x1dff06ae    // global
    .byte 5, 0
    .word 0x216b57b8    // less
    .byte 0, 8
    .word 0x218eb122    // allocate
    .byte 0, 15
    .word 0x27cb3b23    // close
    .byte 0, 27
    .word 0x2d6871c0    // register
    .byte 12, 0
    .word 0x2f7508ef    // equal
    .byte 0, 7
    .word 0x2f91a723    // into
    .byte 4, 0
    .word 0x39386e06    // if
    .byte 6, 2
    .word 0x39b1ddf4    // count
    .byte 1, 0
    .word 0x3b391274    // add
    .byte 0, 0
    .word 0x4124f2e6    // an
    .byte 5, 1
    .word 0x42454824    // to
    .byte 4, 0
    .word 0x425ed3ca    // value
    .byte 1, 0
    .word 0x42c1a561    // subtract
    .byte 0, 1
    .word 0x437c3109    // bitand
    .byte 0, 20
    .word 0x47388410    // it
    .byte 7, 0
    .word 0x48b5725f    // void
    .byte 1, 0
    .word 0x490d162d    // strcopy
    .byte 0, 31
    .word 0x4db211e5    // true
    .byte 8, 0
    .word 0x50c80b99    // greater
    .byte 0, 9
    .word 0x51335fd0    // pop
    .byte 0, 14
    .word 0x513c8d94    // equals
    .byte 0, 7
    .word 0x54019347    // shift
    .byte 0, 23
    .word 0x57251588    // at
    .byte 4, 2
    .word 0x58ba3d97    // strlen
    .byte 0, 30
    .word 0x60075ca5    // bitxor
    .byte 0, 22
    .word 0x61526270    // divide
    .byte 0, 3
    .word 0x645a021f    // byte
    .byte 1, 0
    .word 0x65f46ebf    // boolean
    .byte 1, 0
    .word 0x6a8e75aa    // end
    .byte 10, 0
    .word 0x6a9f8552    // define
    .byte 9, 0
    .word 0x757cbb5b    // negate
    .byte 0, 5
    .word 0x815f1c7b    // buffer
    .byte 1, 0
    .word 0x83d03615    // length
    .byte 0, 28
    .word 0x85ee37bf    // return
    .byte 0, 19
    .word 0x876fffdd    // push
    .byte 0, 13
    .word 0x8a58ad26    // array
    .byte 1, 0
    .word 0x8b3aa710    // character
    .byte 1, 0
    .word 0x95cd8075    // from
    .byte 4, 1
    .word 0x95e97e5e    // int
    .byte 1, 0
    .word 0x9cacde23    // counter
    .byte 1, 0
    .word 0x9d367094    // strcmp
    .byte 0, 29
    .word 0x9ed64249    // function
    .byte 9, 0
    .word 0xa0eb0f08    // double
    .byte 1, 0
    .word 0xa6c45d85    // float
    .byte 1, 0
    .word 0xa73f5c0d    // jump
    .byte 0, 16
    .word 0xa7a8e756    // addressof
    .byte 0, 33
    .word 0xa84c031d    // char
    .byte 1, 0
    .word 0xacf38390    // for
    .byte 6, 4
    .word 0xad7ebfe3    // fetch
    .byte 0, 10
    .word 0xb2f7980d    // invoke
    .byte 0, 18
    .word 0xb3d6d26d    // bitor
    .byte 0, 21
    .word 0xb3f184a9    // call
    .byte 0, 18
    .word 0xb40eb21c    // the
    .byte 5, 0
    .word 0xba226bd5    // short
    .byte 1, 0
    .word 0xbdbf5bf0    // else
    .byte 6, 1
    .word 0xbe1de3b4    // compare
    .byte 0, 6
    .word 0xbfd2c445    // integer
    .byte 1, 0
    .word 0xc2cb5034    // inline
    .byte 11, 0
    .word 0xc2ecdf53    // long
    .byte 1, 0
    .word 0xc7e7bc2e    // store
    .byte 0, 11
    .word 0xc894953d    // bool
    .byte 1, 0
    .word 0xc9326a21    // bitnot
    .byte 0, 24
    .word 0xcb18332c    // that
    .byte 7, 1
    .word 0xccff7e48    // save
    .byte 0, 11
    .word 0xcded1a85    // exit
    .byte 0, 35
    .word 0xcec577d1    // hash
    .byte 0, 32
    .word 0xd35ec4c9    // open
    .byte 0, 26
    .word 0xda2bd281    // this
    .byte 5, 2
    .word 0xdd4e3aa8    // sum
    .byte 0, 0
    .word 0xe40c292c    // a
    .byte 5, 1
    .word 0xe562ea44    // copy
    .byte 0, 12
    .word 0xe60759e9    // load
    .byte 0, 10
    .word 0xe8bee4fa    // halt
    .byte 0, 35
    .word 0xf1d2c19a    // syscall
    .byte 0, 34
    .word 0xf5a30fe6    // goto
    .byte 0, 16
    .word 0xfd8fc87a    // through
    .byte 4, 3
    .word 0xff942445    // multiply
    .byte 0, 2
keyword_table_end:

// Type-noun table (grammar.rs::from_noun + parser.rs::is_known_type_noun --
// identical 18-word sets). Entry: [.byte len][.byte ty][len bytes].
noun_table:
    .byte 7, 0
    .ascii "boolean"
    .byte 4, 0
    .ascii "bool"
    .byte 4, 0
    .ascii "flag"
    .byte 4, 1
    .ascii "byte"
    .byte 5, 2
    .ascii "short"
    .byte 7, 3
    .ascii "integer"
    .byte 3, 3
    .ascii "int"
    .byte 6, 3
    .ascii "number"
    .byte 5, 3
    .ascii "count"
    .byte 7, 3
    .ascii "counter"
    .byte 6, 3
    .ascii "result"
    .byte 5, 3
    .ascii "value"
    .byte 4, 4
    .ascii "long"
    .byte 5, 5
    .ascii "float"
    .byte 6, 6
    .ascii "double"
    .byte 4, 7
    .ascii "char"
    .byte 9, 7
    .ascii "character"
    .byte 6, 7
    .ascii "letter"
noun_table_end:

// --- Output literals ---
s_program:  .ascii "program\n"
s_sp2:      .ascii "  "
s_exec:     .ascii "S EXEC op="
s_ret:      .ascii "S RET"
s_ret_dash: .ascii " -\n"
s_decl:     .ascii "S DECL scope="
s_ty:       .ascii " ty="
s_size:     .ascii " size="
s_name:     .ascii " name="
s_cf:       .ascii "S CF kind="
s_cond:     .ascii "COND\n"
s_body:     .ascii "BODY\n"
s_else:     .ascii "ELSE\n"
s_param:    .ascii "PARAM name="
s_funcdef:  .ascii "S FUNCDEF name="
s_ret08:    .ascii " ret=08\n"
s_asm:      .ascii "S INLINEASM "
s_nop:      .ascii "S NOP\n"
s_var:      .ascii "O VAR name="
s_scope:    .ascii " scope="
s_mods:     .ascii " mods=-\n"
s_imm:      .ascii "O IMM "
s_reg:      .ascii "O REG "
s_physreg:  .ascii "O PHYSREG "
s_arg:      .ascii "O ARG "
s_str:      .ascii "O STR "
s_addr:     .ascii "O ADDR mode="
s_dash_nl:  .ascii "-\n"
s_nl:       .ascii "\n"
s_arg_kw:   .ascii "argument"
s_true_kw:  .ascii "true"
s_false_kw: .ascii "false"
s_array_kw: .ascii "array"

// ===============================================================================
// BSS
// ===============================================================================
.section __DATA,__bss
.align 4
input_buf:   .zero INPUT_BUF_SIZE
token_buf:   .zero TOKEN_BUF_SIZE
tok_array:   .zero TOK_ARRAY_SIZE
pool:        .zero POOL_SIZE
out_buf:     .zero OUT_SIZE
pool_cur:    .zero 8
tok_cursor:  .zero 8

// ===============================================================================
// Text
// ===============================================================================
.section __TEXT,__text

// ===============================================================================
// _fnv1a_32 -- FNV-1a 32-bit hash (BLAKE3 stand-in)
// In:  x0 = ptr, x1 = len
// Out: w0 = hash
// Clobbers: x2, x3, x5, x6 (accumulator in w6 -- w5 is caller-live elsewhere)
// ===============================================================================
.align 4
_fnv1a_32:
    mov w6, #0x9DC5
    movk w6, #0x811C, lsl #16
    cbz x1, 2f
    mov x2, #0
1:  ldrb w3, [x0, x2]
    eor w6, w6, w3
    mov w5, #0x0193
    movk w5, #0x0100, lsl #16
    mul w6, w6, w5
    add x2, x2, #1
    cmp x2, x1
    b.lt 1b
2:  mov w0, w6
    ret

// ===============================================================================
// itoa_append -- append u64 value as i64-decimal to cursor x21
// (Rust: (val as i64).to_string() -- bit 63 set => negative, magnitude = 0 - val)
// In:  x0 = u64 value, x21 = dst cursor
// Out: x21 = advanced cursor
// Clobbers: x0-x7, x9-x11 (leaf)
// ===============================================================================
.align 4
itoa_append:
    mov x9, x0                      // value
    // if bit 63 set -> negative: emit '-', magnitude = 0 - value
    tbz x0, #63, 1f
    mov w2, #'-'
    strb w2, [x21], #1
    neg x9, x0
1:  // u64 -> decimal: collect digits backward into a 20-byte stack scratch
    sub sp, sp, #32
    mov x3, #0                      // digit count
    mov x4, #10
2:  udiv x5, x9, x4
    msub x6, x5, x4, x9             // remainder
    add w6, w6, #'0'
    strb w6, [sp, x3]
    add x3, x3, #1
    mov x9, x5
    cbnz x9, 2b
    // digits are least-significant-first in scratch; write reversed
3:  cbz x3, 4f
    sub x3, x3, #1
    ldrb w6, [sp, x3]
    strb w6, [x21], #1
    b 3b
4:  add sp, sp, #32
    ret

// ===============================================================================
// parse_i64_clean -- validate (ptr,len) as i64 after removing ',' (Rust:
// clean.parse::<i64>().is_ok()). Optional leading '+'/'-' in the comma-stripped
// stream; then >=1 digit; magnitude <= 2^63-1 (positive) or <= 2^63 (negative).
// In:  x0 = ptr, x1 = len
// Out: w0 = 1 valid number / 0 not
// Clobbers: x2-x10 (leaf)
// ===============================================================================
.align 4
parse_i64_clean:
    mov x2, #0                      // i
    mov w3, #0                      // seen any stream char
    mov w4, #0                      // negative flag
    mov x5, #0                      // magnitude (u64)
    mov w6, #0                      // digit count
1:  cmp x2, x1
    b.ge 8f
    ldrb w7, [x0, x2]
    cmp w7, #0x2C                   // ','
    b.eq 3f
    cbnz w3, 2f
    mov w3, #1                      // first stream char
    cmp w7, #'+'
    b.eq 3f
    cmp w7, #'-'
    b.ne 2f
    mov w4, #1
    b 3f
2:  // must be a digit
    sub w8, w7, #'0'
    cmp w8, #9
    b.hi 9f                         // not a digit -> invalid
    // mag = mag*10 + d, overflow check: mag > (u64max - d)/10
    mov x9, #0xFFFF
    movk x9, #0xFFFF, lsl #16
    movk x9, #0xFFFF, lsl #32
    movk x9, #0xFFFF, lsl #48       // u64max
    sub x9, x9, x8
    mov x10, #10
    udiv x9, x9, x10                // (u64max - d)/10
    cmp x5, x9
    b.hi 9f                         // overflow
    mul x5, x5, x10
    add x5, x5, x8
    add w6, w6, #1
3:  add x2, x2, #1
    b 1b
8:  // end: need >=1 digit
    cbz w6, 9f
    // range: pos <= 2^63-1 ; neg <= 2^63
    cbnz w4, 81f
    mov x9, #0xFFFF
    movk x9, #0xFFFF, lsl #16
    movk x9, #0xFFFF, lsl #32
    movk x9, #0x7FFF, lsl #48       // 2^63-1
    cmp x5, x9
    b.hi 9f
    mov w0, #1
    ret
81: mov x9, #1
    lsl x9, x9, #63                 // 2^63
    cmp x5, x9
    b.hi 9f
    mov w0, #1
    ret
9:  mov w0, #0
    ret

// ===============================================================================
// kw_lookup -- linear scan of keyword_table for an id hash
// In:  w0 = id hash
// Out: w0 = cat, w1 = sub, w2 = 1 found / 0 not found
// Clobbers: x3-x6 (leaf)
// ===============================================================================
.align 4
kw_lookup:
    adrp x3, keyword_table@PAGE
    add x3, x3, keyword_table@PAGEOFF
    adrp x4, keyword_table_end@PAGE
    add x4, x4, keyword_table_end@PAGEOFF
1:  cmp x3, x4
    b.ge 8f
    ldr w5, [x3]
    cmp w5, w0
    b.eq 6f
    add x3, x3, #6
    b 1b
6:  ldrb w0, [x3, #4]
    ldrb w1, [x3, #5]
    mov w2, #1
    ret
8:  mov w2, #0
    ret

// ===============================================================================
// resolve -- token_map::resolve (raw mode: keyword table, else POS fallback)
// In:  w0 = id hash, w1 = pos
// Out: w0 = cat, w1 = sub
// ===============================================================================
.align 4
resolve:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    mov w19, w1                     // pos
    bl kw_lookup
    cbnz w2, 9f
    cmp w19, #POS_NOUN
    b.ne 1f
    mov w0, #CAT_DATA
    mov w1, #0
    b 9f
1:  cmp w19, #POS_LITERAL
    b.eq 2f
    cmp w19, #POS_STRING
    b.eq 2f
    mov w0, #CAT_IGNORED
    mov w1, #0
    b 9f
2:  mov w0, #CAT_LITERAL
    mov w1, #0
9:  ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// noun_lookup -- scan noun_table for (ptr,len)
// In:  x0 = ptr, x1 = len
// Out: w0 = 1 found / 0 not, w1 = ty when found
// Clobbers: x3-x8 (leaf)
// ===============================================================================
.align 4
noun_lookup:
    adrp x3, noun_table@PAGE
    add x3, x3, noun_table@PAGEOFF
    adrp x4, noun_table_end@PAGE
    add x4, x4, noun_table_end@PAGEOFF
1:  cmp x3, x4
    b.ge 8f
    ldrb w5, [x3]                   // entry len
    cmp w5, w1
    b.ne 7f
    // compare bytes at x3+2 vs x0
    mov x6, #0
2:  cmp x6, x1
    b.ge 6f
    ldrb w7, [x3, #2]
    add x7, x3, x6
    ldrb w7, [x7, #2]
    ldrb w8, [x0, x6]
    cmp w7, w8
    b.ne 7f
    add x6, x6, #1
    b 2b
6:  ldrb w1, [x3, #1]               // ty
    mov w0, #1
    ret
7:  add x3, x3, #2
    add x3, x3, x5                  // next entry
    b 1b
8:  mov w0, #0
    ret

// ===============================================================================
// parse_usize_val -- Rust str::parse::<usize>: optional '+', >=1 digit,
// no '-', overflow -> fail.
// In:  x0 = ptr, x1 = len
// Out: w0 = 1 ok / 0 fail, x1 = value when ok
// Clobbers: x2-x8 (leaf)
// ===============================================================================
.align 4
parse_usize_val:
    cbz x1, 9f
    mov x2, #0                      // i
    ldrb w3, [x0]
    cmp w3, #'+'
    b.ne 1f
    mov x2, #1
    cmp x2, x1
    b.ge 9f                         // lone '+'
1:  mov x4, #0                      // value
2:  cmp x2, x1
    b.ge 8f
    ldrb w3, [x0, x2]
    sub w3, w3, #'0'
    cmp w3, #9
    b.hi 9f
    // overflow check: val > (u64max - d)/10 -> fail
    mov x5, #0xFFFF
    movk x5, #0xFFFF, lsl #16
    movk x5, #0xFFFF, lsl #32
    movk x5, #0xFFFF, lsl #48
    sub x5, x5, x3
    mov x6, #10
    udiv x5, x5, x6
    cmp x4, x5
    b.hi 9f
    mul x4, x4, x6
    add x4, x4, x3
    add x2, x2, #1
    b 2b
8:  mov x1, x4
    mov w0, #1
    ret
9:  mov w0, #0
    ret

// ===============================================================================
// parse_i64_val -- Rust str::parse::<i64>: optional '+'/'-', >=1 digit,
// magnitude <= 2^63-1 (pos) / 2^63 (neg).
// In:  x0 = ptr, x1 = len
// Out: w0 = 1 ok / 0 fail, x1 = signed value when ok
// Clobbers: x2-x9 (leaf)
// ===============================================================================
.align 4
parse_i64_val:
    cbz x1, 9f
    mov x2, #0                      // i
    mov w4, #0                      // negative flag
    ldrb w3, [x0]
    cmp w3, #'+'
    b.eq 1f
    cmp w3, #'-'
    b.ne 2f
    mov w4, #1
1:  mov x2, #1
    cmp x2, x1
    b.ge 9f                         // lone sign
2:  mov x5, #0                      // magnitude
    // limit: neg -> 2^63, pos -> 2^63-1
    mov x6, #1
    lsl x6, x6, #63                 // 2^63
    cbnz w4, 3f
    sub x6, x6, #1                  // 2^63-1
3:  cmp x2, x1
    b.ge 8f
    ldrb w3, [x0, x2]
    sub w3, w3, #'0'
    cmp w3, #9
    b.hi 9f
    // overflow check: mag > (limit - d)/10 -> fail
    sub x7, x6, x3
    mov x8, #10
    udiv x7, x7, x8
    cmp x5, x7
    b.hi 9f
    mul x5, x5, x8
    add x5, x5, x3
    add x2, x2, #1
    b 3b
8:  cbz w4, 81f
    neg x5, x5
81: mov x1, x5
    mov w0, #1
    ret
9:  mov w0, #0
    ret

// ===============================================================================
// store_token -- append one token record to tok_array (cursor in tok_cursor)
// In: w0 = pos, w1 = cat, w2 = sub, x3 = lemma ptr, x4 = lemma len
// Clobbers: x5, x6 (leaf). Overflow -> exit(2).
// ===============================================================================
.align 4
store_token:
    adrp x5, tok_cursor@PAGE
    add x5, x5, tok_cursor@PAGEOFF
    ldr x6, [x5]
    adrp x7, tok_array@PAGE
    add x7, x7, tok_array@PAGEOFF
    add x8, x7, #TOK_ARRAY_SIZE
    cmp x6, x8
    b.hs 9f
    str w0, [x6, #T_POS]
    str w1, [x6, #T_CAT]
    str w2, [x6, #T_SUB]
    str x3, [x6, #T_LEM]
    str x4, [x6, #T_LEMLEN]
    add x6, x6, #TOK_REC_SIZE
    str x6, [x5]
    ret
9:  mov x0, #2
    mov x16, #1                     // SYS_exit
    svc #0x80

// ===============================================================================
// pool_copy -- copy len bytes into the lemma pool
// In:  x0 = src ptr, x1 = len
// Out: x0 = pool ptr (start of copy)
// Clobbers: x2-x6 (leaf). Overflow -> exit(2).
// ===============================================================================
.align 4
pool_copy:
    adrp x2, pool_cur@PAGE
    add x2, x2, pool_cur@PAGEOFF
    ldr x3, [x2]
    add x4, x3, x1
    adrp x5, pool@PAGE
    add x5, x5, pool@PAGEOFF
    add x6, x5, #POOL_SIZE
    cmp x4, x6
    b.hi 9f
    str x4, [x2]
    mov x6, #0
    mov x2, x3                      // keep start
1:  cmp x6, x1
    b.ge 8f
    ldrb w4, [x0, x6]
    strb w4, [x3, x6]
    add x6, x6, #1
    b 1b
8:  mov x0, x2
    ret
9:  mov x0, #2
    mov x16, #1
    svc #0x80

// ===============================================================================
// pool_copy_clean -- copy (ptr,len) into pool skipping ',' (Rust: clean lemma)
// In:  x0 = src ptr, x1 = len
// Out: x0 = pool ptr, x1 = copied length
// Clobbers: x2-x8 (leaf). Overflow -> exit(2).
// ===============================================================================
.align 4
pool_copy_clean:
    adrp x2, pool_cur@PAGE
    add x2, x2, pool_cur@PAGEOFF
    ldr x3, [x2]
    mov x4, #0                      // src i
    mov x5, x3                      // dst cursor
    adrp x6, pool@PAGE
    add x6, x6, pool@PAGEOFF
    add x7, x6, #POOL_SIZE
1:  cmp x4, x1
    b.ge 8f
    ldrb w8, [x0, x4]
    cmp w8, #0x2C                   // ','
    b.eq 2f
    cmp x5, x7
    b.hs 9f
    strb w8, [x5], #1
2:  add x4, x4, #1
    b 1b
8:  adrp x2, pool_cur@PAGE
    add x2, x2, pool_cur@PAGEOFF
    str x5, [x2]
    mov x0, x3
    sub x1, x5, x3
    ret
9:  mov x0, #2
    mov x16, #1
    svc #0x80

// ===============================================================================
// e_bytes -- append (x0 ptr, x1 len) to the output buffer at cursor x21
// Clobbers: x2-x5 (leaf). Overflow -> exit(2).
// ===============================================================================
.align 4
e_bytes:
    adrp x2, out_buf@PAGE
    add x2, x2, out_buf@PAGEOFF
    mov x3, #OUT_SIZE
    add x3, x2, x3
    add x4, x21, x1
    cmp x4, x3
    b.hi 9f
    mov x2, #0
1:  cmp x2, x1
    b.ge 8f
    ldrb w3, [x0, x2]
    strb w3, [x21, x2]
    add x2, x2, #1
    b 1b
8:  add x21, x21, x1
    ret
9:  mov x0, #2
    mov x16, #1
    svc #0x80

// ===============================================================================
// e_byte -- append one byte to output at x21
// In: w0 = byte. Clobbers: x2, x3 (leaf). Overflow -> exit(2).
// ===============================================================================
.align 4
e_byte:
    adrp x2, out_buf@PAGE
    add x2, x2, out_buf@PAGEOFF
    mov x3, #OUT_SIZE
    add x3, x2, x3
    cmp x21, x3
    b.hs 9f
    strb w0, [x21], #1
    ret
9:  mov x0, #2
    mov x16, #1
    svc #0x80

// ===============================================================================
// e_indent -- append x20 copies of "  "
// Clobbers: x0-x5, x9 (saves x30)
// ===============================================================================
.align 4
e_indent:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x9, #0
1:  cmp x9, x20
    b.ge 8f
    adrp x0, s_sp2@PAGE
    add x0, x0, s_sp2@PAGEOFF
    mov x1, #2
    bl e_bytes
    add x9, x9, #1
    b 1b
8:  ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// e_hex2 -- append w0 as exactly two lowercase hex digits (%02x)
// In: w0 = value (only low byte emitted). Clobbers: x0-x3, x9 (saves x30)
// ===============================================================================
.align 4
e_hex2:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w9, w0
    lsr w0, w9, #4
    bl 1f
    and w0, w9, #0xF
    bl 1f
    ldp x29, x30, [sp], #16
    ret
1:  // nibble w0 -> hex char -> e_byte
    cmp w0, #10
    b.lt 2f
    add w0, w0, #'a' - 10
    b 3f
2:  add w0, w0, #'0'
3:  stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// e_i64 -- append x0 as signed decimal (delegates to itoa_append)
// ===============================================================================
.align 4
e_i64:
    b itoa_append

// ===============================================================================
// emit_string -- string literal segment: synthetic POS_STRING vector
// Lemma = raw segment bytes (pointer into input_buf -- segments are verbatim).
// In: x0 = ptr, x1 = len
// ===============================================================================
.align 4
emit_string:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    mov x19, x0                     // keep ptr
    mov x20, x1                     // keep len
    bl _fnv1a_32                    // w0 = hash(text)
    mov w1, #POS_STRING
    bl resolve                      // w0 = cat, w1 = sub (keyword table first!)
    mov w2, w1                      // sub
    mov w1, w0                      // cat
    mov w0, #POS_STRING
    mov x3, x19
    mov x4, x20
    bl store_token
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// emit_token -- transform (lowercase + hex->decimal) then classify and store
// (Rust: preprocess_hex_literals per code segment, split_whitespace, then
//  clean.parse::<i64>() decides POS_LITERAL vs synthetic POS_NOUN)
// In: x0 = ptr (into input_buf), x1 = len
// ===============================================================================
.align 4
emit_token:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!
    stp x27, x28, [sp, #-16]!

    mov x19, x0                     // src ptr
    mov x20, x1                     // src len
    adrp x21, token_buf@PAGE
    add x21, x21, token_buf@PAGEOFF // dst cursor
    mov x23, #0                     // src index

// -- transform loop: lowercase + hex literal rewrite --
1:  cmp x23, x20
    b.ge 90f
    ldrb w0, [x19, x23]
    // hex literal?  '0' [xX] <hexdigit>...
    cmp w0, #'0'
    b.ne 8f
    add x2, x23, #1
    cmp x2, x20
    b.ge 8f                         // bare '0' at end of token
    ldrb w1, [x19, x2]
    orr w1, w1, #0x20
    cmp w1, #'x'
    b.ne 8f
    add x2, x23, #2
    cmp x2, x20
    b.ge 8f                         // "0x" at end -> literal copy
    ldrb w1, [x19, x2]
    // hexdigit? value -> w3, else fall through to literal copy
    sub w3, w1, #'0'
    cmp w3, #9
    b.ls 3f
    orr w4, w1, #0x20
    sub w3, w4, #'a'
    cmp w3, #5
    b.hi 8f                         // "0x" + non-hex -> literal copy
    add w3, w3, #10
3:  // accumulate hex value with overflow detection (Rust: u64::from_str_radix --
  // rejects on VALUE overflow, not digit count; leading zeros never overflow)
  // x28 = digit count, x27 = value, x26 = overflow flag
    mov x28, #0
    mov x27, #0
    mov x26, #0
4:  add x5, x23, #2
    add x5, x5, x28
    cmp x5, x20
    b.ge 5f
    ldrb w1, [x19, x5]
    sub w3, w1, #'0'
    cmp w3, #9
    b.ls 41f
    orr w4, w1, #0x20
    sub w3, w4, #'a'
    cmp w3, #5
    b.hi 5f                         // end of digit run
    add w3, w3, #10
41: add x28, x28, #1                // w3 = digit value 0..15
    lsr x6, x27, #60                // top nibble set -> next shift overflows
    cbnz x6, 42f
    lsl x27, x27, #4
    orr x27, x27, x3
    b 4b
42: mov x26, #1                     // overflow: keep counting, freeze value
    b 4b
5:  cbnz x26, 60f                   // overflow -> emit literal "0x"+digits
    // append itoa(value) to token_buf
    mov x0, x27
    bl itoa_append                  // advances x21; clobbers x0-x7,x9-x11
    add x23, x23, #2
    add x23, x23, x28               // consume "0x"+digits
    b 1b
60: // overflow: emit "0x" + digits (lowercased) literally
    mov w0, #'0'
    strb w0, [x21], #1
    mov w0, #'x'
    strb w0, [x21], #1
    mov x5, #0
61: add x6, x23, #2
    add x6, x6, x5
    ldrb w0, [x19, x6]
    cmp w0, #'A'
    b.lt 62f
    cmp w0, #'Z'
    b.gt 62f
    add w0, w0, #32
62: strb w0, [x21], #1
    add x5, x5, #1
    cmp x5, x28
    b.lt 61b
    add x23, x23, #2
    add x23, x23, x28
    b 1b
8:  // plain char: lowercase copy
    cmp w0, #'A'
    b.lt 81f
    cmp w0, #'Z'
    b.gt 81f
    add w0, w0, #32
81: strb w0, [x21], #1
    add x23, x23, #1
    b 1b

90: // transformed length
    adrp x0, token_buf@PAGE
    add x0, x0, token_buf@PAGEOFF
    sub x22, x21, x0                // x22 = transformed length
    mov x21, x0                     // x21 = token start (scratch)

    // classify: i64 after comma removal?
    mov x0, x21
    mov x1, x22
    bl parse_i64_clean              // w0 = 1 number / 0 word
    cbnz w0, 20f

    // -- word: id = fnv(transformed), POS_NOUN; lemma = transformed (verbatim,
    //    commas kept -- Rust: lemmas.push(lower.clone())) --
    mov x0, x21
    mov x1, x22
    bl _fnv1a_32
    mov w1, #POS_NOUN
    bl resolve                      // w0 = cat, w1 = sub
    mov x24, x0                     // cat (in w24)
    mov x25, x1                     // sub (in w25)
    mov x0, x21
    mov x1, x22
    bl pool_copy                    // x0 = pool ptr
    mov x3, x0
    mov x4, x22
    mov w0, #POS_NOUN
    mov w1, w24
    mov w2, w25
    bl store_token
    b 30f

20: // -- number: id = fnv(transformed), POS_LITERAL; lemma = comma-stripped
    //    (Rust: lemmas.push(clean.clone())) --
    mov x0, x21
    mov x1, x22
    bl _fnv1a_32
    mov w1, #POS_LITERAL
    bl resolve                      // w0 = cat, w1 = sub (keyword collision possible)
    mov x24, x0
    mov x25, x1
    mov x0, x21
    mov x1, x22
    bl pool_copy_clean              // x0 = pool ptr, x1 = clean len
    mov x3, x0
    mov x4, x1
    mov w0, #POS_LITERAL
    mov w1, w24
    mov w2, w25
    bl store_token

30:
    ldp x27, x28, [sp], #16
    ldp x25, x26, [sp], #16
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// _main -- fused single pass: comment strip + string segments + token split
// (Rust: strip_comments -> segment extraction -> per-code-segment hex preprocess
//  and split_whitespace; fused here with identical observable behavior)
// Then: parse the token array and dump the AST.
// ===============================================================================
.global _main
.align 4
_main:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!

    // read stdin
    mov x0, #0
    adrp x1, input_buf@PAGE
    add x1, x1, input_buf@PAGEOFF
    mov x2, INPUT_BUF_SIZE
    mov x16, #3                     // SYS_read
    svc #0x80

    // init token array cursor
    adrp x1, tok_array@PAGE
    add x1, x1, tok_array@PAGEOFF
    adrp x2, tok_cursor@PAGE
    add x2, x2, tok_cursor@PAGEOFF
    str x1, [x2]

    // init lemma pool cursor (BSS is zero-init; pool_copy depends on this)
    adrp x1, pool@PAGE
    add x1, x1, pool@PAGEOFF
    adrp x2, pool_cur@PAGE
    add x2, x2, pool_cur@PAGEOFF
    str x1, [x2]

    adrp x19, input_buf@PAGE
    add x19, x19, input_buf@PAGEOFF // cursor
    add x20, x19, x0                // end
    mov x21, #0                     // token/string start
    mov w22, #0                     // in_string flag
    mov w23, #0                     // token active flag

1:  cmp x19, x20
    b.ge 90f
    ldrb w0, [x19]
    cbnz w22, 20f                   // inside string literal?

    // -- code mode --
    cmp w0, #'"'
    b.eq 10f
    cmp w0, #'#'
    b.eq 11f
    cmp w0, #' '
    b.eq 12f
    cmp w0, #'\t'
    b.eq 12f
    cmp w0, #'\n'
    b.eq 12f
    cmp w0, #'\r'
    b.eq 12f
    cmp w0, #0x0B
    b.eq 12f
    cmp w0, #0x0C
    b.eq 12f
    // regular char: begin token if idle
    cbnz w23, 2f
    mov w23, #1
    mov x21, x19
2:  add x19, x19, #1
    b 1b

10: // '"' outside string: flush token, enter string
    cbz w23, 101f
    mov x0, x21
    sub x1, x19, x21
    bl emit_token
    mov w23, #0
101: mov w22, #1
    add x21, x19, #1                // string starts after the quote
    add x19, x19, #1
    b 1b

20: // -- string mode --
    cmp w0, #'"'
    b.eq 21f
    add x19, x19, #1
    b 1b
21: // closing quote: emit [x21, x19)
    mov x0, x21
    sub x1, x19, x21
    bl emit_string
    mov w22, #0
    add x19, x19, #1
    b 1b

11: // '#': flush token, skip to newline (comment strip, preserving '\n')
    cbz w23, 111f
    mov x0, x21
    sub x1, x19, x21
    bl emit_token
    mov w23, #0
111: add x19, x19, #1
    cmp x19, x20
    b.ge 90f
    ldrb w0, [x19]
    cmp w0, #'\n'
    b.ne 111b
    add x19, x19, #1                // consume the newline (whitespace)
    b 1b

12: // whitespace: flush token
    cbz w23, 121f
    mov x0, x21
    sub x1, x19, x21
    bl emit_token
    mov w23, #0
121: add x19, x19, #1
    b 1b

90: // end of input: flush pending token, then unterminated string if any
    cbz w23, 91f
    mov x0, x21
    sub x1, x19, x21
    bl emit_token
    mov w23, #0
91: cbz w22, 92f
    mov x0, x21
    sub x1, x19, x21
    bl emit_string
92: bl run_parser                   // never returns (writes dump, exits)

// ===============================================================================
// Parser -- parser.rs recursive descent over the token array.
//
// State registers (stable across the whole parse phase):
//   x19 = token index        x20 = emit depth
//   x21 = output cursor      x22 = token array base      x23 = token count
// Scratch: x0-x15 per AAPCS. p_* locals live in x24-x28 (saved/restored).
// Status convention: w0 = 0 ok / 1 error / 2 ok-and-Addressed (parse_operand).
// Catch sites snapshot (x21,x20) before parse_statement; on error they restore
// both and skip one token -- parser.rs drops the partial AST identically.
// ===============================================================================

// -- p_peek -- x0 = current token ptr or 0 --
.align 4
p_peek:
    cmp x19, x23
    b.hs 1f
    mov x0, #TOK_REC_SIZE
    mul x0, x19, x0
    add x0, x22, x0
    ret
1:  mov x0, #0
    ret

// -- p_advance -- consume one token (Rust: advance, saturating at end) --
.align 4
p_advance:
    cmp x19, x23
    b.hs 1f
    add x19, x19, #1
1:  ret

// -- p_is_at_end -- w0 = 1 when input exhausted --
.align 4
p_is_at_end:
    cmp x19, x23
    cset w0, hs
    ret

// -- p_is_operand_start -- parser.rs::is_operand_start --
// Data/Register/PhysicalRegister/Addressing/Literal/TypeModifier/CF(Sequence)
// -> 1. Scope is NOT an operand start (articles start declarations).
.align 4
p_is_operand_start:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl p_peek
    cbz x0, 9f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.eq 8f
    cmp w1, #CAT_TYPEMOD
    b.eq 8f
    cmp w1, #CAT_ADDRESSING
    b.eq 8f
    cmp w1, #CAT_REGISTER
    b.eq 8f
    cmp w1, #CAT_LITERAL
    b.eq 8f
    cmp w1, #CAT_PHYSREG
    b.eq 8f
    cmp w1, #CAT_CONTROLFLOW
    b.ne 9f
    ldr w1, [x0, #T_SUB]
    cmp w1, #FLOW_SEQUENCE
    b.eq 8f
9:  mov w0, #0
    ldp x29, x30, [sp], #16
    ret
8:  mov w0, #1
    ldp x29, x30, [sp], #16
    ret

// -- p_try_array_size -- parser.rs::try_parse_array_size --
// Literal + POS_LITERAL + usize-parse ok + n>0 => consume, return it.
// Out: w0 = 1 found / 0 not, x1 = size when found
.align 4
p_try_array_size:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    bl p_peek
    cbz x0, 9f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 9f
    ldr w1, [x0, #T_POS]
    cmp w1, #POS_LITERAL
    b.ne 9f
    ldr x24, [x0, #T_LEM]
    ldr x25, [x0, #T_LEMLEN]
    mov x0, x24
    mov x1, x25
    bl parse_usize_val
    cbz w0, 9f
    cbz x1, 9f                      // n > 0 required
    mov x24, x1
    bl p_advance
    mov x1, x24
    mov w0, #1
    b 8f
9:  mov w0, #0
8:  ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_from_noun -- grammar.rs::from_noun: w0 = ty (default Int) --
.align 4
p_from_noun:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl noun_lookup
    cbz w0, 1f
    mov w0, w1
    b 2f
1:  mov w0, #TYPE_INT
2:  ldp x29, x30, [sp], #16
    ret

// -- mem_eq -- w0 = 1 when (x0,x2) bytes == (x1,x2) bytes --
.align 4
mem_eq:
    mov x3, #0
1:  cmp x3, x2
    b.ge 8f
    ldrb w4, [x0, x3]
    ldrb w5, [x1, x3]
    cmp w4, w5
    b.ne 9f
    add x3, x3, #1
    b 1b
8:  mov w0, #1
    ret
9:  mov w0, #0
    ret

// ===============================================================================
// Line emitters (all advance x21; depth from x20)
// ===============================================================================

// -- emit_s_exec -- w0 = op: "S EXEC op=<hh>\n" --
.align 4
emit_s_exec:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    mov w24, w0
    bl e_indent
    adrp x0, s_exec@PAGE
    add x0, x0, s_exec@PAGEOFF
    mov x1, #10
    bl e_bytes
    mov w0, w24
    bl e_hex2
    mov w0, #'\n'
    bl e_byte
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- emit_s_ret -- w0 = has_value: "S RET\n" or "S RET -\n" --
.align 4
emit_s_ret:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    mov w24, w0
    bl e_indent
    adrp x0, s_ret@PAGE
    add x0, x0, s_ret@PAGEOFF
    mov x1, #5
    bl e_bytes
    cbz w24, 1f
    mov w0, #'\n'
    bl e_byte
    b 2f
1:  adrp x0, s_ret_dash@PAGE
    add x0, x0, s_ret_dash@PAGEOFF
    mov x1, #3
    bl e_bytes
2:  ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- emit_s_decl -- w0 = scope, w1 = ty, x2 = name ptr, x3 = name len,
//                  w4 = has_size, x5 = size --
.align 4
emit_s_decl:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    sub sp, sp, #16
    mov w24, w0                     // scope
    mov w25, w1                     // ty
    mov x26, x2                     // name ptr
    mov x27, x3                     // name len
    str w4, [sp]                    // has_size
    str x5, [sp, #8]                // size
    bl e_indent
    adrp x0, s_decl@PAGE
    add x0, x0, s_decl@PAGEOFF
    mov x1, #13
    bl e_bytes
    mov w0, w24
    bl e_hex2
    adrp x0, s_ty@PAGE
    add x0, x0, s_ty@PAGEOFF
    mov x1, #4
    bl e_bytes
    mov w0, w25
    bl e_hex2
    adrp x0, s_size@PAGE
    add x0, x0, s_size@PAGEOFF
    mov x1, #6
    bl e_bytes
    ldr w4, [sp]
    cbz w4, 1f
    ldr x0, [sp, #8]
    bl e_i64
    b 2f
1:  mov w0, #'-'
    bl e_byte
2:  adrp x0, s_name@PAGE
    add x0, x0, s_name@PAGEOFF
    mov x1, #6
    bl e_bytes
    mov x0, x26
    mov x1, x27
    bl e_bytes
    mov w0, #'\n'
    bl e_byte
    add sp, sp, #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- emit_s_cf -- w0 = kind: "S CF kind=<hh>\n" --
.align 4
emit_s_cf:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    mov w24, w0
    bl e_indent
    adrp x0, s_cf@PAGE
    add x0, x0, s_cf@PAGEOFF
    mov x1, #10
    bl e_bytes
    mov w0, w24
    bl e_hex2
    mov w0, #'\n'
    bl e_byte
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- emit_section -- w0 = 0 COND / 1 BODY / 2 ELSE --
.align 4
emit_section:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cmp w0, #0
    b.eq 1f
    cmp w0, #1
    b.eq 2f
    adrp x10, s_else@PAGE
    add x10, x10, s_else@PAGEOFF
    b 3f
1:  adrp x10, s_cond@PAGE
    add x10, x10, s_cond@PAGEOFF
    b 3f
2:  adrp x10, s_body@PAGE
    add x10, x10, s_body@PAGEOFF
3:  bl e_indent
    mov x0, x10
    mov x1, #5
    bl e_bytes
    ldp x29, x30, [sp], #16
    ret

// -- emit_cond_none -- "-\n" (empty condition) --
.align 4
emit_cond_none:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl e_indent
    adrp x0, s_dash_nl@PAGE
    add x0, x0, s_dash_nl@PAGEOFF
    mov x1, #2
    bl e_bytes
    ldp x29, x30, [sp], #16
    ret

// -- emit_s_nop -- "S NOP\n" --
.align 4
emit_s_nop:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl e_indent
    adrp x0, s_nop@PAGE
    add x0, x0, s_nop@PAGEOFF
    mov x1, #6
    bl e_bytes
    ldp x29, x30, [sp], #16
    ret

// -- emit_s_funcdef -- x0 = name ptr, x1 = len --
.align 4
emit_s_funcdef:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    mov x11, x1
    bl e_indent
    adrp x0, s_funcdef@PAGE
    add x0, x0, s_funcdef@PAGEOFF
    mov x1, #15
    bl e_bytes
    mov x0, x10
    mov x1, x11
    bl e_bytes
    adrp x0, s_ret08@PAGE
    add x0, x0, s_ret08@PAGEOFF
    mov x1, #8
    bl e_bytes
    ldp x29, x30, [sp], #16
    ret

// -- emit_param -- x0 = name ptr, x1 = len, w2 = ty --
.align 4
emit_param:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    mov x11, x1
    mov w12, w2
    bl e_indent
    adrp x0, s_param@PAGE
    add x0, x0, s_param@PAGEOFF
    mov x1, #11
    bl e_bytes
    mov x0, x10
    mov x1, x11
    bl e_bytes
    adrp x0, s_ty@PAGE
    add x0, x0, s_ty@PAGEOFF
    mov x1, #4
    bl e_bytes
    mov w0, w12
    bl e_hex2
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// -- emit_s_inlineasm -- x0 = text ptr, x1 = len --
.align 4
emit_s_inlineasm:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    mov x11, x1
    bl e_indent
    adrp x0, s_asm@PAGE
    add x0, x0, s_asm@PAGEOFF
    mov x1, #12
    bl e_bytes
    mov x0, x10
    mov x1, x11
    bl e_bytes
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// -- emit_o_var -- x0 = name ptr, x1 = len, w2 = scope --
.align 4
emit_o_var:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    mov x11, x1
    mov w12, w2
    bl e_indent
    adrp x0, s_var@PAGE
    add x0, x0, s_var@PAGEOFF
    mov x1, #11
    bl e_bytes
    mov x0, x10
    mov x1, x11
    bl e_bytes
    adrp x0, s_scope@PAGE
    add x0, x0, s_scope@PAGEOFF
    mov x1, #7
    bl e_bytes
    mov w0, w12
    bl e_hex2
    adrp x0, s_mods@PAGE
    add x0, x0, s_mods@PAGEOFF
    mov x1, #8
    bl e_bytes
    ldp x29, x30, [sp], #16
    ret

// -- emit_o_imm -- x0 = signed value --
.align 4
emit_o_imm:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    bl e_indent
    adrp x0, s_imm@PAGE
    add x0, x0, s_imm@PAGEOFF
    mov x1, #6
    bl e_bytes
    mov x0, x10
    bl e_i64
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// -- emit_o_arg -- x0 = index --
.align 4
emit_o_arg:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    bl e_indent
    adrp x0, s_arg@PAGE
    add x0, x0, s_arg@PAGEOFF
    mov x1, #6
    bl e_bytes
    mov x0, x10
    bl e_i64
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// -- emit_o_reg -- w0 = reg alias --
.align 4
emit_o_reg:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w10, w0
    bl e_indent
    adrp x0, s_reg@PAGE
    add x0, x0, s_reg@PAGEOFF
    mov x1, #6
    bl e_bytes
    mov w0, w10
    bl e_hex2
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// -- emit_o_addr -- w0 = mode --
.align 4
emit_o_addr:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w10, w0
    bl e_indent
    adrp x0, s_addr@PAGE
    add x0, x0, s_addr@PAGEOFF
    mov x1, #12
    bl e_bytes
    mov w0, w10
    bl e_hex2
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// -- emit_o_str -- x0 = ptr, x1 = len --
.align 4
emit_o_str:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    mov x11, x1
    bl e_indent
    adrp x0, s_str@PAGE
    add x0, x0, s_str@PAGEOFF
    mov x1, #6
    bl e_bytes
    mov x0, x10
    mov x1, x11
    bl e_bytes
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// -- emit_o_physreg -- x0 = ptr, x1 = len --
.align 4
emit_o_physreg:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x10, x0
    mov x11, x1
    bl e_indent
    adrp x0, s_physreg@PAGE
    add x0, x0, s_physreg@PAGEOFF
    mov x1, #10
    bl e_bytes
    mov x0, x10
    mov x1, x11
    bl e_bytes
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_statement -- parser.rs::parse_statement dispatch
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_statement:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    bl p_peek
    cbz x0, 90f
    ldr w24, [x0, #T_CAT]
    ldr w25, [x0, #T_SUB]
    cmp w24, #CAT_OPERATION
    b.ne 1f
    mov w0, w25
    bl p_parse_execute
    b 99f
1:  cmp w24, #CAT_CONTROLFLOW
    b.ne 2f
    cmp w25, #FLOW_FORLOOP
    b.ne 11f
    bl p_parse_for_loop
    b 99f
11: mov w0, w25
    bl p_parse_control_flow
    b 99f
2:  cmp w24, #CAT_FUNCTIONDEF
    b.ne 3f
    bl p_parse_funcdef
    b 99f
3:  cmp w24, #CAT_INLINEASM
    b.ne 4f
    bl p_parse_inline_asm
    b 99f
4:  cmp w24, #CAT_SCOPE
    b.ne 5f
    bl p_parse_decl_scoped
    b 99f
5:  cmp w24, #CAT_DATA
    b.ne 6f
    bl p_parse_decl_noun
    b 99f
6:  cmp w24, #CAT_LITERAL
    b.ne 7f
    bl p_parse_literal_stmt
    b 99f
7:  // Ignored + `_` catch-all (BlockEnd, Addressing, Register, PhysicalRegister,
    // TypeModifier, ExecModifier): skip one token, emit Nop -- parser.rs:127-135
    bl p_advance
    bl emit_s_nop
    mov w0, #0
    b 99f
90: mov w0, #1
99: ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_execute -- parser.rs::parse_execute
// In:  w0 = op discriminant
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_execute:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    mov w24, w0                     // op
    bl p_advance                    // consume the verb
    cmp w24, #INS_RETURN
    b.ne 1f
    // -- Return: at most ONE operand --
    bl p_is_at_end
    cbnz w0, 11f
    bl p_is_operand_start
    cbz w0, 11f
    mov w0, #1
    bl emit_s_ret                   // "S RET\n"
    add x20, x20, #1
    bl p_parse_operand
    cmp w0, #1
    b.eq 90f
    sub x20, x20, #1
    mov w0, #0
    b 99f
11: mov w0, #0
    bl emit_s_ret                   // "S RET -\n"
    mov w0, #0
    b 99f
1:  cmp w24, #INS_CALL
    b.ne 2f
    // -- Call: next token (any category) is the function name --
    mov w0, w24
    bl emit_s_exec
    add x20, x20, #1
    bl p_peek
    cbz x0, 12f
    ldr x24, [x0, #T_LEM]
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl emit_o_var
12: // remaining tokens are arguments (normal operand parsing)
    bl p_is_at_end
    cbnz w0, 13f
    bl p_is_operand_start
    cbz w0, 13f
    bl p_parse_operand
    cmp w0, #1
    b.eq 90f
    b 12b
13: sub x20, x20, #1
    mov w0, #0
    b 99f
2:  // -- general: operand loop with prev_was_addressed rule --
    mov w0, w24
    bl emit_s_exec
    add x20, x20, #1
    mov w25, #0                     // last_was_addressed
20: bl p_is_at_end
    cbnz w0, 21f
    bl p_is_operand_start
    cbz w0, 21f
    cbz w25, 22f
    // after an Addressed operand: continue only if next is also Addressing
    bl p_peek
    ldr w0, [x0, #T_CAT]
    cmp w0, #CAT_ADDRESSING
    b.ne 21f
22: bl p_parse_operand
    cmp w0, #1
    b.eq 90f
    cmp w0, #2
    cset w25, eq
    b 20b
21: sub x20, x20, #1
    mov w0, #0
    b 99f
90: mov w0, #1
99: ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_control_flow -- parser.rs::parse_control_flow
// In:  w0 = FlowKind
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_control_flow:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    str x28, [sp, #-16]!
    mov w24, w0                     // kind
    bl p_advance                    // consume the conjunction
    mov x28, x20                    // D
    mov w0, w24
    bl emit_s_cf
    add x20, x28, #1                // depth = D+1
    cmp w24, #FLOW_CONDITIONAL
    b.eq 1f
    cmp w24, #FLOW_LOOP
    b.ne 5f
1:  // -- condition: first statement after if/while --
    mov w0, #0
    bl emit_section                 // COND
    add x20, x28, #2                // depth = D+2
    bl p_is_at_end
    cbnz w0, 2f
    bl p_peek
    ldr w0, [x0, #T_CAT]
    cmp w0, #CAT_BLOCKEND
    b.eq 2f
    mov x26, x21                    // mark
    mov x27, x20                    // mdepth
    bl p_parse_statement
    cbz w0, 4f
    // Err -> condition None; position NOT advanced (parser.rs:218)
    mov x21, x26
    mov x20, x27
    bl emit_cond_none
    b 4f
2:  bl emit_cond_none
4:  add x20, x28, #1                // depth = D+1
5:  mov w0, #1
    bl emit_section                 // BODY
    add x20, x28, #2                // depth = D+2
    mov w25, #0                     // in_else = 0
6:  bl p_is_at_end
    cbnz w0, 8f
    bl p_peek
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_BLOCKEND
    b.ne 60f
    bl p_advance                    // consume "end"
    b 8f
60: cmp w1, #CAT_CONTROLFLOW
    b.ne 61f
    ldr w2, [x0, #T_SUB]
    cmp w2, #FLOW_BRANCH
    b.ne 61f
    cbnz w25, 61f
    bl p_advance                    // consume "else"
    add x20, x28, #1
    mov w0, #2
    bl emit_section                 // ELSE
    add x20, x28, #2
    mov w25, #1
    b 6b
61: mov x26, x21
    mov x27, x20
    bl p_parse_statement
    cbz w0, 6b
    mov x21, x26
    mov x20, x27
    bl p_advance                    // error recovery: skip one token
    b 6b
8:  cbnz w25, 9f
    add x20, x28, #1
    mov w0, #2
    bl emit_section                 // ELSE (empty)
9:  mov x20, x28                    // depth = D
    mov w0, #0
    ldr x28, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_decl_scoped -- parser.rs::parse_declaration_or_operand_stmt (raw mode:
// entered only for Scope tokens; the glob/local TypeModifier quirk is dead code)
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_decl_scoped:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    str x28, [sp, #-16]!
    bl p_peek
    ldr w24, [x0, #T_SUB]           // scope
    bl p_advance
    // expect Data or Register noun
    bl p_peek
    cbz x0, 90f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.eq 1f
    cmp w1, #CAT_REGISTER
    b.ne 90f
1:  ldr x26, [x0, #T_LEM]           // lemma (type noun or bare name)
    ldr x27, [x0, #T_LEMLEN]
    mov x0, x26
    mov x1, x27
    bl p_from_noun                  // w0 = ty (modifiers impossible in raw)
    mov w25, w0
    mov x0, x26
    mov x1, x27
    bl noun_lookup                  // w0 = is_known_type_noun
    mov w28, w0
    bl p_advance
    cbz w28, 2f
    // known type noun: a following Data/Register token is the variable name
    bl p_peek
    cbz x0, 2f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.eq 11f
    cmp w1, #CAT_REGISTER
    b.ne 2f
11: ldr x26, [x0, #T_LEM]
    ldr x27, [x0, #T_LEMLEN]
    bl p_advance
2:  bl p_try_array_size             // w0 found, x1 size
    mov w4, w0
    mov x5, x1
    mov w0, w24
    mov w1, w25
    mov x2, x26
    mov x3, x27
    bl emit_s_decl
    mov w0, #0
    b 99f
90: mov w0, #1
99: ldr x28, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_decl_noun -- parser.rs::parse_declaration_from_noun
// Two-noun rule WITHOUT known-noun check; "array <size> <name>" special.
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_decl_noun:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    str x28, [sp, #-16]!
    bl p_peek
    ldr x26, [x0, #T_LEM]           // first lemma
    ldr x27, [x0, #T_LEMLEN]
    bl p_advance
    // -- "array" special (lemma compare) --
    cmp x27, #5
    b.ne 2f
    mov x0, x26
    adrp x1, s_array_kw@PAGE
    add x1, x1, s_array_kw@PAGEOFF
    mov x2, #5
    bl mem_eq
    cbz w0, 2f
    // array: size = Literal ? usize(lemma).unwrap_or(0) : 256
    mov x25, #256
    bl p_peek
    cbz x0, 1f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 1f
    ldr x2, [x0, #T_LEM]
    ldr x3, [x0, #T_LEMLEN]
    mov x0, x2
    mov x1, x3
    bl parse_usize_val              // any POS -- Rust matches Literal only
    cbz w0, 12f
    mov x25, x1
    b 13f
12: mov x25, #0
13: bl p_advance
1:  // name: any next token (EOF -> Err)
    bl p_peek
    cbz x0, 90f
    ldr x26, [x0, #T_LEM]
    ldr x27, [x0, #T_LEMLEN]
    bl p_advance
    mov w0, #SCOPE_LOCAL
    mov w1, #TYPE_ARRAY
    mov x2, x26
    mov x3, x27
    mov w4, #1
    mov x5, x25
    bl emit_s_decl
    mov w0, #0
    b 99f
2:  // regular declaration
    mov x0, x26
    mov x1, x27
    bl p_from_noun
    mov w25, w0                     // ty
    // second noun (no known-noun check -- parser.rs:419-434)
    bl p_peek
    cbz x0, 3f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.eq 21f
    cmp w1, #CAT_REGISTER
    b.ne 3f
21: ldr x26, [x0, #T_LEM]
    ldr x27, [x0, #T_LEMLEN]
    bl p_advance
3:  bl p_try_array_size             // w0 found, x1 size
    mov w4, w0
    mov x5, x1
    mov w0, #SCOPE_LOCAL
    mov w1, w25
    mov x2, x26
    mov x3, x27
    bl emit_s_decl
    mov w0, #0
    b 99f
90: mov w0, #1
99: ldr x28, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_literal_stmt -- parser.rs::parse_literal_statement (Nop execute)
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_literal_stmt:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #INS_NOP
    bl emit_s_exec
    add x20, x20, #1
    bl p_parse_operand
    cmp w0, #1
    b.eq 90f
    sub x20, x20, #1
    mov w0, #0
    b 99f
90: mov w0, #1
99: ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_operand -- parser.rs::parse_operand
// Out: w0 = 0 ok / 1 err / 2 ok-and-Addressed
// ===============================================================================
.align 4
p_parse_operand:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    str x28, [sp, #-16]!
    bl p_peek
    cbz x0, 90f
    ldr w28, [x0, #T_POS]
    ldr w24, [x0, #T_CAT]
    ldr w25, [x0, #T_SUB]
    ldr x26, [x0, #T_LEM]
    ldr x27, [x0, #T_LEMLEN]

    cmp w24, #CAT_ADDRESSING
    b.ne 1f
    // -- Addressed operand: mode + nested target --
    bl p_advance
    mov w0, w25
    bl emit_o_addr
    add x20, x20, #1
    bl p_parse_operand
    cmp w0, #1
    b.eq 90f
    sub x20, x20, #1
    mov w0, #2
    b 99f

1:  cmp w24, #CAT_SCOPE
    b.ne 2f
    // -- scoped noun phrase (determiner + Data noun) --
    bl p_advance
    bl p_peek
    cbz x0, 90f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.ne 90f
    ldr x26, [x0, #T_LEM]
    ldr x27, [x0, #T_LEMLEN]
    bl p_advance
    mov x0, x26
    mov x1, x27
    mov w2, w25
    bl emit_o_var
    mov w0, #0
    b 99f

2:  cmp w24, #CAT_DATA
    b.ne 3f
    // -- bare noun (+ "argument N" special) --
    bl p_advance
    cmp x27, #8
    b.ne 22f
    mov x0, x26
    adrp x1, s_arg_kw@PAGE
    add x1, x1, s_arg_kw@PAGEOFF
    mov x2, #8
    bl mem_eq
    cbz w0, 22f
    bl p_peek
    cbz x0, 22f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 22f
    ldr x2, [x0, #T_LEM]
    ldr x3, [x0, #T_LEMLEN]
    mov x0, x2
    mov x1, x3
    bl parse_usize_val              // unwrap_or(0) on failure
    cbz w0, 21f
    mov x24, x1
    b 23f
21: mov x24, #0
23: bl p_advance
    mov x0, x24
    bl emit_o_arg
    mov w0, #0
    b 99f
22: mov x0, x26
    mov x1, x27
    mov w2, #SCOPE_LOCAL
    bl emit_o_var
    mov w0, #0
    b 99f

3:  cmp w24, #CAT_REGISTER
    b.ne 4f
    bl p_advance
    mov w0, w25
    bl emit_o_reg
    mov w0, #0
    b 99f

4:  cmp w24, #CAT_PHYSREG
    b.ne 5f
    bl p_advance
    bl p_peek
    cbz x0, 90f
    ldr x26, [x0, #T_LEM]
    ldr x27, [x0, #T_LEMLEN]
    bl p_advance
    mov x0, x26
    mov x1, x27
    bl emit_o_physreg
    mov w0, #0
    b 99f

5:  cmp w24, #CAT_LITERAL
    b.ne 6f
    bl p_advance
    cmp w28, #POS_STRING
    b.ne 51f
    mov x0, x26
    mov x1, x27
    bl emit_o_str
    mov w0, #0
    b 99f
51: cmp x27, #4
    b.ne 52f
    mov x0, x26
    adrp x1, s_true_kw@PAGE
    add x1, x1, s_true_kw@PAGEOFF
    mov x2, #4
    bl mem_eq
    cbz w0, 52f
    mov x0, #1
    bl emit_o_imm
    mov w0, #0
    b 99f
52: cmp x27, #5
    b.ne 53f
    mov x0, x26
    adrp x1, s_false_kw@PAGE
    add x1, x1, s_false_kw@PAGEOFF
    mov x2, #5
    bl mem_eq
    cbz w0, 53f
    mov x0, #0
    bl emit_o_imm
    mov w0, #0
    b 99f
53: mov x0, x26
    mov x1, x27
    bl parse_i64_val                // unwrap_or(0) on failure
    cbz w0, 54f
    mov x0, x1
    b 55f
54: mov x0, #0
55: bl emit_o_imm
    mov w0, #0
    b 99f

6:  cmp w24, #CAT_CONTROLFLOW
    b.ne 90f
    cmp w25, #FLOW_SEQUENCE
    b.ne 90f
    // Sequence conjunction -- consume and continue to next operand
    bl p_advance
    bl p_parse_operand
    b 99f

90: mov w0, #1
99: ldr x28, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_inline_asm -- parser.rs::parse_inline_assembly
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_inline_asm:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    bl p_advance                    // consume "inline"
    bl p_peek
    cbz x0, 90f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 90f
    ldr w1, [x0, #T_POS]
    cmp w1, #POS_STRING
    b.ne 90f
    ldr x24, [x0, #T_LEM]
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    mov x0, x24
    mov x1, x25
    bl emit_s_inlineasm
    mov w0, #0
    b 99f
90: mov w0, #1
99: ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_funcdef -- parser.rs::parse_function_def
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_funcdef:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    str x28, [sp, #-16]!
    sub sp, sp, #16                 // [sp]=mark, [sp+8]=mdepth
    bl p_advance                    // consume "define"
    bl p_peek
    cbz x0, 90f
    ldr x24, [x0, #T_LEM]           // function name (any category)
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    mov x26, x20                    // D
    mov x0, x24
    mov x1, x25
    bl emit_s_funcdef
    add x20, x26, #1                // depth = D+1
    // optional parameter list: "with <type> <name> [with <type> <name>]..."
    bl p_peek
    cbz x0, 4f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_ADDRESSING
    b.ne 4f
    ldr w1, [x0, #T_SUB]
    cmp w1, #ADDR_BY
    b.ne 4f
    bl p_advance                    // consume leading "with"
1:  bl p_peek
    cbz x0, 4f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_ADDRESSING
    b.ne 2f
    ldr w2, [x0, #T_SUB]
    cmp w2, #ADDR_BY
    b.ne 2f
    bl p_advance                    // optional "with" before each param
    b 1b
2:  cmp w1, #CAT_DATA
    b.ne 4f
    ldr x24, [x0, #T_LEM]           // type lemma
    ldr x25, [x0, #T_LEMLEN]
    mov x0, x24
    mov x1, x25
    bl p_from_noun
    mov w27, w0                     // ty
    bl p_advance
    // param name: accept unless BlockEnd/ControlFlow/FunctionDef/Addressing
    bl p_peek
    cbz x0, 3f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_BLOCKEND
    b.eq 3f
    cmp w1, #CAT_CONTROLFLOW
    b.eq 3f
    cmp w1, #CAT_FUNCTIONDEF
    b.eq 3f
    cmp w1, #CAT_ADDRESSING
    b.eq 3f
    ldr x24, [x0, #T_LEM]
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    mov x0, x24
    mov x1, x25
    mov w2, w27
    bl emit_param
    b 1b
3:  // single noun -- param name = type lemma, default type Int
    mov x0, x24
    mov x1, x25
    mov w2, #TYPE_INT
    bl emit_param
    b 1b
4:  // body
    mov w0, #1
    bl emit_section                 // BODY
    add x20, x26, #2                // depth = D+2
5:  bl p_is_at_end
    cbnz w0, 6f
    bl p_peek
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_BLOCKEND
    b.ne 51f
    bl p_advance                    // consume "end"
    b 6f
51: str x21, [sp]
    str x20, [sp, #8]
    bl p_parse_statement
    cbz w0, 5b
    ldr x21, [sp]
    ldr x20, [sp, #8]
    bl p_advance                    // error recovery: skip one token
    b 5b
6:  mov x20, x26                    // depth = D
    mov w0, #0
    b 99f
90: mov w0, #1
99: add sp, sp, #16
    ldr x28, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// p_parse_for_loop -- parser.rs::parse_for_loop
// Desugars to: Sequence[ Declare var; Store start->var;
//   Loop(Less var end){ body; Add var 1; Store Accumulator->var } ]
// Out: w0 = 0 ok / 1 err
// ===============================================================================
.align 4
p_parse_for_loop:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    str x28, [sp, #-16]!
    sub sp, sp, #16                 // [sp]=mark, [sp+8]=mdepth
    bl p_advance                    // consume "for"
    bl p_peek
    cbz x0, 90f
    ldr x24, [x0, #T_LEM]           // var name (any category)
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    // optional "from" (any Addressing token)
    bl p_peek
    cbz x0, 1f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_ADDRESSING
    b.ne 1f
    bl p_advance
1:  // start value: Literal -> i64(lemma).unwrap_or(0), else 0 (not consumed)
    mov x26, #0
    bl p_peek
    cbz x0, 2f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 2f
    ldr x2, [x0, #T_LEM]
    ldr x3, [x0, #T_LEMLEN]
    mov x0, x2
    mov x1, x3
    bl parse_i64_val
    cbz w0, 11f
    mov x26, x1
    b 12f
11: mov x26, #0
12: bl p_advance
2:  // optional "to" (any Addressing token)
    bl p_peek
    cbz x0, 3f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_ADDRESSING
    b.ne 3f
    bl p_advance
3:  // end value: Literal -> i64; Data/Register -> consume + Err; else 0
    mov x27, #0
    bl p_peek
    cbz x0, 4f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 31f
    ldr x2, [x0, #T_LEM]
    ldr x3, [x0, #T_LEMLEN]
    mov x0, x2
    mov x1, x3
    bl parse_i64_val
    cbz w0, 32f
    mov x27, x1
    b 33f
32: mov x27, #0
33: bl p_advance
    b 4f
31: cmp w1, #CAT_DATA
    b.eq 34f
    cmp w1, #CAT_REGISTER
    b.ne 4f
34: bl p_advance
    b 90f                           // Err: end value must be a literal
4:  // -- emit desugared wrapper --
    mov x28, x20                    // D
    mov w0, #FLOW_SEQUENCE
    bl emit_s_cf                    // S CF kind=00
    add x20, x28, #1
    mov w0, #1
    bl emit_section                 // BODY
    add x20, x28, #2
    mov w0, #SCOPE_LOCAL
    mov w1, #TYPE_INT
    mov x2, x24
    mov x3, x25
    mov w4, #0
    mov x5, #0
    bl emit_s_decl                  // declare var (Int, Local)
    mov w0, #INS_STORE
    bl emit_s_exec                  // store start into var
    add x20, x28, #3
    mov x0, x26
    bl emit_o_imm                   // O IMM start
    mov w0, #ADDR_INTO
    bl emit_o_addr
    add x20, x28, #4
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl emit_o_var
    add x20, x28, #2
    mov w0, #FLOW_LOOP
    bl emit_s_cf                    // while
    add x20, x28, #3
    mov w0, #0
    bl emit_section                 // COND
    add x20, x28, #4
    mov w0, #INS_LESS
    bl emit_s_exec                  // less var end
    add x20, x28, #5
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl emit_o_var
    mov x0, x27
    bl emit_o_imm                   // O IMM end
    add x20, x28, #3
    mov w0, #1
    bl emit_section                 // BODY
    add x20, x28, #4
5:  // body statements until "end" or halt
    bl p_is_at_end
    cbnz w0, 6f
    bl p_peek
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_BLOCKEND
    b.eq 51f
    cmp w1, #CAT_OPERATION
    b.ne 52f
    ldr w2, [x0, #T_SUB]
    cmp w2, #INS_HALT
    b.ne 52f
51: bl p_advance                    // consume "end"/halt
    b 6f
52: str x21, [sp]
    str x20, [sp, #8]
    bl p_parse_statement
    cbz w0, 5b
    ldr x21, [sp]
    ldr x20, [sp, #8]
    bl p_advance                    // error recovery: skip one token
    b 5b
6:  // appended increment: add var 1; store it into var
    mov w0, #INS_ADD
    bl emit_s_exec
    add x20, x28, #5
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl emit_o_var
    mov x0, #1
    bl emit_o_imm
    add x20, x28, #4
    mov w0, #INS_STORE
    bl emit_s_exec
    add x20, x28, #5
    mov w0, #0                      // RegAlias::Accumulator
    bl emit_o_reg
    mov w0, #ADDR_INTO
    bl emit_o_addr
    add x20, x28, #6
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl emit_o_var
    add x20, x28, #3
    mov w0, #2
    bl emit_section                 // ELSE (while -- empty)
    add x20, x28, #1
    mov w0, #2
    bl emit_section                 // ELSE (sequence -- empty)
    mov x20, x28                    // depth = D
    mov w0, #0
    b 99f
90: mov w0, #1
99: add sp, sp, #16
    ldr x28, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// run_parser -- parser.rs::parse entry: program header, statement loop with
// error recovery, single flush, exit(0). Never returns.
// ===============================================================================
.align 4
run_parser:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #16                 // [sp]=mark, [sp+8]=mdepth
    // init parse-phase state
    mov x19, #0                     // token index
    mov x20, #0                     // depth
    adrp x21, out_buf@PAGE
    add x21, x21, out_buf@PAGEOFF   // out cursor
    adrp x22, tok_array@PAGE
    add x22, x22, tok_array@PAGEOFF // token base
    adrp x0, tok_cursor@PAGE
    add x0, x0, tok_cursor@PAGEOFF
    ldr x0, [x0]
    sub x0, x0, x22
    mov x1, #TOK_REC_SIZE
    udiv x23, x0, x1                // token count
    // header
    adrp x0, s_program@PAGE
    add x0, x0, s_program@PAGEOFF
    mov x1, #8
    bl e_bytes
    mov x20, #1                     // statements at depth 1
1:  bl p_is_at_end
    cbnz w0, 2f
    str x21, [sp]                   // mark
    str x20, [sp, #8]               // mdepth
    bl p_parse_statement
    cbz w0, 1b
    ldr x21, [sp]                   // discard partial statement output
    ldr x20, [sp, #8]
    bl p_advance                    // error recovery: skip one token
    b 1b
2:  // flush: write(1, out_buf, cursor - out_buf)
    adrp x1, out_buf@PAGE
    add x1, x1, out_buf@PAGEOFF
    sub x2, x21, x1
    mov x0, #1
    mov x16, #4                     // SYS_write
    svc #0x80
    mov x0, #0
    mov x16, #1                     // SYS_exit
    svc #0x80
