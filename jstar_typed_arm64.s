// ===============================================================================
// JStar Phases 6-9 -- Raw Tokenizer + Token Map + Parser + Type Checker
// ARM64 (Apple Silicon, macOS)
// ===============================================================================
// Port of jstar/mod.rs::tokenize_jstar_raw + jstar/token_map.rs::resolve +
// jstar/parser.rs::parse + jstar/typechecker.rs::check, raw mode
// (parse(&lemmas,&lemmas,&vectors) => original == lemma for every token).
//
// Unlike v4 (streaming dump), this stage MATERIALIZES the AST: the parser
// builds an arena-allocated tree, the type checker walks it annotating types
// in place (Rust builds a separate TypedProgram -- observably identical to
// in-place annotation), then a third walk emits the canonical typed dump.
// This is the representation later stages (ir.rs, codegen) consume.
//
// Output: canonical typed-AST dump (contract with typecheck_ref.py oracle):
//   tprogram
//     T EXEC op=00 ret=01
//       O IMM 1 ty=01
//       O ADDR mode=00 ty=03
//         O VAR name=result scope=00 ty=03
//
// Line grammar:
//   tprogram
//   T EXEC op=<hh> ret=<ty>           operands nested below
//   T DECL scope=<hh> ty=<ty> size=<dec|-> name=<raw>
//   T CF kind=<hh>                    COND section only when kindin{02,03}
//   COND / BODY / ELSE                section markers; '-' = empty condition
//   T RET ty=<ty> | T RET ty=08 -     operand nested below
//   T FUNCDEF name=<raw> ret=<ty>     PARAM lines + BODY section
//   PARAM name=<raw> ty=<ty>
//   T INLINEASM <raw>
//   T NOP
//   O VAR name=<raw> scope=<hh> ty=<ty>
//   O IMM <dec> ty=<ty>
//   O REG <hh> ty=<ty>
//   O PHYSREG <raw> ty=<ty>
//   O ARG <dec> ty=<ty>
//   O STR <raw> ty=04                 (TypedOperand::ty(): StringLiteral -> Long)
//   O ADDR mode=<hh> ty=<ty>          target nested below
//   <ty> = 2-hex discriminant, or "09[<dec>]" for JStarType::Array(n)
//
// Raw-mode proofs (verified against the Rust ground truth @ 0107c79):
//   * TypeModifier/ExecModifier unreachable in raw mode (resolve only yields
//     them from POS_ADJECTIVE/POS_ADVERB; raw synthesizes NOUN/LITERAL/
//     STRING only) -- modifiers always empty; glob/local quirk dead.
//   * JStarStatement::Label unreachable -- no parser construction site and no
//     token category feeds one.
//   * String segments resolve through the keyword table first (quoted "end"
//     is BlockEnd, not a string literal).
//   * check() is infallible in practice: no path constructs Err; the
//     MorphResult plumbing always yields Ok.
//   * Symbol table: Rust HashMap insert-overwrites; only get/insert used,
//     never iterated -- FNV open addressing is observably identical.
//   * Symbol.scope stored but never read in Rust -- omitted here.
//
// Error model: parser.rs uses Result + drop-partial-AST recovery. Catch
// sites snapshot the three arena cursors (stmt/op/param) before
// parse_statement and restore them on error, then skip one token -- the
// partial node subgraph becomes unreferenced garbage, exactly like Rust's
// dropped Vec. Allocators zero records on every alloc, so rewound memory
// is clean on reuse.
//
// Hash: FNV-1a 32-bit as BLAKE3-truncated-i32 stand-in (documented
// deviation; keyword table + symbol table both use it consistently).
//
// AAPCS64. macOS BSD syscalls: read=3, write=4, exit=1 via x16 + svc #0x80.
// Resource guards (mirror Rust heap OOM abort): arena/buffer exhaustion ->
// exit(2). Input limited to 256 KiB (one read).
//
// Hardware rules learned from v4.1 (Apple Silicon traps, QEMU tolerates):
// no ldp/stp with duplicate destination registers; no x18; no writeback
// aliases. Single-register str/ldr used for lone saves.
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

// --- JStarInstruction discriminants (token_map.rs declaration order) ---
.equ INS_ADD,           0
.equ INS_COMPARE,       6
.equ INS_EQUAL,         7
.equ INS_LESS,          8
.equ INS_GREATER,       9
.equ INS_STORE,         11
.equ INS_PUSH,          13
.equ INS_JUMP,          16
.equ INS_JUMPIF,        17
.equ INS_CALL,          18
.equ INS_RETURN,        19
.equ INS_STRCMP,        29
.equ INS_STRLEN,        30
.equ INS_STRCOPY,       31
.equ INS_ADDRESSOF,     33
.equ INS_SYSCALL,       34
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
.equ TYPE_BYTE,         1
.equ TYPE_SHORT,        2
.equ TYPE_INT,          3
.equ TYPE_LONG,         4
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

// AST arenas. Worst case is for-loop desugar: 5 source tokens -> 7 stmts +
// 10 ops; 157286 tokens => ~220k stmts / ~315k ops. Sized >=1.4* above.
.equ STMT_REC_SIZE,     80              // tag + 8 slots + next
.equ STMT_MAX,          262144
.equ STMT_ARENA_SIZE,   20971520        // 262144 * 80
.equ OP_REC_SIZE,       48              // tag + scope + 2 slots + ty + arr + next
.equ OP_MAX,            524288
.equ OP_ARENA_SIZE,     25165824        // 524288 * 48
.equ PARAM_REC_SIZE,    32              // ty, name ptr, name len, next
.equ PARAM_MAX,         65536
.equ PARAM_ARENA_SIZE,  2097152         // 65536 * 32

// Symbol table (open addressing, linear probe, power-of-two slots)
.equ SYM_SLOTS,         32768
.equ SYM_MASK,          32767
.equ SYM_REC_SIZE,      40              // name ptr(0=empty), len, ty, arr, pad
.equ SYM_ARENA_SIZE,    1310720         // 32768 * 40

// Token record field offsets
.equ T_POS,             0
.equ T_CAT,             8
.equ T_SUB,             16
.equ T_LEM,             24
.equ T_LEMLEN,          32

// Statement tags
.equ S_EXEC,            0
.equ S_DECL,            1
.equ S_CF,              2
.equ S_RET,             3
.equ S_FUNC,            4
.equ S_ASM,             5
.equ S_NOP,             6

// Statement record slots (tag at +0; slots A..H at +8..+64; next at +72)
.equ ST_A,              8
.equ ST_B,              16
.equ ST_C,              24
.equ ST_D,              32
.equ ST_E,              40
.equ ST_F,              48
.equ ST_G,              56
.equ ST_H,              64
.equ ST_NEXT,           72
// Variant packing:
//   EXEC: A=op        B=ops_head   C=ret_ty   D=ret_arr
//   DECL: A=scope     B=ty         C=arr_size D=size     E=has_size F=name G=namelen
//   CF:   A=kind      B=cond       C=body     D=else
//   RET:  A=value     B=ty         C=arr
//   FUNC: A=name      B=namelen    C=params   D=count    E=body     F=ret_ty(8)
//   ASM:  A=text      B=textlen

// Operand tags
.equ O_VAR,             0
.equ O_IMM,             1
.equ O_REG,             2
.equ O_PHYS,            3
.equ O_ARG,             4
.equ O_STR,             5
.equ O_ADDR,            6

// Operand record slots (tag at +0 u32; scope at +4 u32 (VAR only))
.equ OP_A,              8
.equ OP_B,              16
.equ OP_TY,             24
.equ OP_ARR,            32
.equ OP_NEXT,           40
// Variant packing:
//   VAR:  +4=scope A=name B=namelen TY/ARR
//   IMM:  A=value TY
//   REG:  A=alias TY
//   PHYS: A=name B=namelen TY
//   ARG:  A=idx TY
//   STR:  A=text B=textlen           (no stored ty; ty()=Long at query)
//   ADDR: A=mode B=target TY/ARR

// Param record slots
.equ PR_TY,             0
.equ PR_NAME,           8
.equ PR_NAMELEN,        16
.equ PR_NEXT,           24

// Symbol record slots
.equ SY_NAME,           0
.equ SY_NAMELEN,        8
.equ SY_TY,             16
.equ SY_ARR,            24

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
s_tprogram: .ascii "tprogram\n"
s_sp2:      .ascii "  "
s_texec:    .ascii "T EXEC op="
s_ret_ty:   .ascii " ret="
s_tret:     .ascii "T RET ty="
s_ret_dash: .ascii " -\n"
s_tdecl:    .ascii "T DECL scope="
s_ty:       .ascii " ty="
s_size:     .ascii " size="
s_name:     .ascii " name="
s_tcf:      .ascii "T CF kind="
s_cond:     .ascii "COND\n"
s_body:     .ascii "BODY\n"
s_else:     .ascii "ELSE\n"
s_param:    .ascii "PARAM name="
s_tfuncdef: .ascii "T FUNCDEF name="
s_tasm:     .ascii "T INLINEASM "
s_tnop:     .ascii "T NOP\n"
s_var:      .ascii "O VAR name="
s_scope:    .ascii " scope="
s_imm:      .ascii "O IMM "
s_reg:      .ascii "O REG "
s_physreg:  .ascii "O PHYSREG "
s_arg:      .ascii "O ARG "
s_str:      .ascii "O STR "
s_str_ty:   .ascii " ty=04\n"
s_addr:     .ascii "O ADDR mode="
s_dash_nl:  .ascii "-\n"
s_nl:       .ascii "\n"
s_arr_open: .ascii "09["
s_arr_close:.ascii "]"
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
stmt_arena:  .zero STMT_ARENA_SIZE
op_arena:    .zero OP_ARENA_SIZE
param_arena: .zero PARAM_ARENA_SIZE
sym_arena:   .zero SYM_ARENA_SIZE
pool_cur:    .zero 8
tok_cursor:  .zero 8
stmt_cur:    .zero 8
op_cur:      .zero 8
param_cur:   .zero 8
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
// Chunk 3 -- arena allocators, symbol table, mem_eq, p_from_noun
// ===============================================================================

// ===============================================================================
// stmt_alloc -- allocate one zeroed statement record (STMT_REC_SIZE bytes)
// Out: x0 = record ptr. Clobbers: x1-x4 (leaf). Overflow -> exit(2).
// Zeroing uses single-register str only -- the hardware-proven idiom from the
// v4.1 SIGILL lesson: ship no unverified ldp/stp forms (header section H).
// ===============================================================================
.align 4
stmt_alloc:
    adrp x1, stmt_cur@PAGE
    add x1, x1, stmt_cur@PAGEOFF
    ldr x0, [x1]
    adrp x2, stmt_arena@PAGE
    add x2, x2, stmt_arena@PAGEOFF
    mov x3, #STMT_ARENA_SIZE
    add x3, x2, x3
    add x4, x0, #STMT_REC_SIZE
    cmp x4, x3
    b.hi 9f
    str x4, [x1]
    // zero 80 bytes with single-register stores (hardware-proven idiom)
    str xzr, [x0]
    str xzr, [x0, #8]
    str xzr, [x0, #16]
    str xzr, [x0, #24]
    str xzr, [x0, #32]
    str xzr, [x0, #40]
    str xzr, [x0, #48]
    str xzr, [x0, #56]
    str xzr, [x0, #64]
    str xzr, [x0, #72]
    ret
9:  mov x0, #2
    mov x16, #1
    svc #0x80

// ===============================================================================
// op_alloc -- allocate one zeroed operand record (OP_REC_SIZE bytes)
// Out: x0 = record ptr. Clobbers: x1-x4 (leaf). Overflow -> exit(2).
// ===============================================================================
.align 4
op_alloc:
    adrp x1, op_cur@PAGE
    add x1, x1, op_cur@PAGEOFF
    ldr x0, [x1]
    adrp x2, op_arena@PAGE
    add x2, x2, op_arena@PAGEOFF
    mov x3, #OP_ARENA_SIZE
    add x3, x2, x3
    add x4, x0, #OP_REC_SIZE
    cmp x4, x3
    b.hi 9f
    str x4, [x1]
    str xzr, [x0]
    str xzr, [x0, #8]
    str xzr, [x0, #16]
    str xzr, [x0, #24]
    str xzr, [x0, #32]
    str xzr, [x0, #40]
    ret
9:  mov x0, #2
    mov x16, #1
    svc #0x80

// ===============================================================================
// param_alloc -- allocate one zeroed param record (PARAM_REC_SIZE bytes)
// Out: x0 = record ptr. Clobbers: x1-x4 (leaf). Overflow -> exit(2).
// ===============================================================================
.align 4
param_alloc:
    adrp x1, param_cur@PAGE
    add x1, x1, param_cur@PAGEOFF
    ldr x0, [x1]
    adrp x2, param_arena@PAGE
    add x2, x2, param_arena@PAGEOFF
    mov x3, #PARAM_ARENA_SIZE
    add x3, x2, x3
    add x4, x0, #PARAM_REC_SIZE
    cmp x4, x3
    b.hi 9f
    str x4, [x1]
    str xzr, [x0]
    str xzr, [x0, #8]
    str xzr, [x0, #16]
    str xzr, [x0, #24]
    ret
9:  mov x0, #2
    mov x16, #1
    svc #0x80

// ===============================================================================
// mem_eq -- w0 = 1 when (x0,x2) bytes == (x1,x2) bytes  (verbatim from v4.1)
// ===============================================================================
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
// p_from_noun -- grammar.rs::from_noun: w0 = ty (default Int)  (verbatim v4.1)
// In: x0 = ptr, x1 = len
// ===============================================================================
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

// ===============================================================================
// sym_probe -- open-addressing probe for symbol slot (HashMap stand-in)
// Rust: symbols: HashMap<String, Symbol> -- only get/insert, never iterated,
// so FNV-1a + linear probing is observably identical (proven in header section D4).
// In:  x0 = name ptr, x1 = name len
// Out: w0 = 1 match / 0 empty-slot, x1 = record ptr (match or first empty)
// Table full (SYM_SLOTS probes) -> exit(2). Clobbers: x2-x5, x19-x22 saved.
// ===============================================================================
.align 4
sym_probe:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    mov x19, x0                     // name
    mov x20, x1                     // len
    bl _fnv1a_32                    // w0 = hash(name)
    and w21, w0, #SYM_MASK          // slot index
    mov x22, #0                     // probe count
1:  cmp x22, #SYM_SLOTS
    b.hs 9f
    adrp x2, sym_arena@PAGE
    add x2, x2, sym_arena@PAGEOFF
    mov w3, #SYM_REC_SIZE
    umaddl x2, w21, w3, x2          // rec = base + idx*SYM_REC_SIZE
    ldr x4, [x2, #SY_NAME]
    cbz x4, 8f                      // empty slot -> insert point
    ldr x5, [x2, #SY_NAMELEN]
    cmp x5, x20
    b.ne 2f
    mov x0, x19
    mov x1, x4
    mov x2, x20
    bl mem_eq                       // clobbers x3-x5 only
    cbnz w0, 7f                     // match
2:  add w21, w21, #1
    and w21, w21, #SYM_MASK
    add x22, x22, #1
    b 1b
7:  // match: recompute record ptr (clobbered by call)
    adrp x1, sym_arena@PAGE
    add x1, x1, sym_arena@PAGEOFF
    mov w3, #SYM_REC_SIZE
    umaddl x1, w21, w3, x1
    mov w0, #1
    b 90f
8:  mov x1, x2                      // empty slot ptr (no call since computed)
    mov w0, #0
90: ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret
9:  mov x0, #2
    mov x16, #1
    svc #0x80

// ===============================================================================
// sym_lookup -- Rust: symbols.get(name)
// In:  x0 = name ptr, x1 = name len
// Out: w0 = 1 found / 0 miss; when found: x1 = rec, w2 = ty, x3 = arr
// ===============================================================================
.align 4
sym_lookup:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl sym_probe
    cbz w0, 8f
    ldr w2, [x1, #SY_TY]
    ldr x3, [x1, #SY_ARR]
8:  ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// sym_insert -- Rust: symbols.insert(name, Symbol{ty,..}) -- overwrite on match
// In: x0 = name ptr, x1 = name len, w2 = ty, x3 = arr
// ===============================================================================
.align 4
sym_insert:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    mov x19, x0
    mov x20, x1
    mov w21, w2                     // w-write zero-extends x21
    mov x22, x3
    bl sym_probe                    // x1 = rec (match or empty)
    str x19, [x1, #SY_NAME]
    str x20, [x1, #SY_NAMELEN]
    str x21, [x1, #SY_TY]           // full-width store, upper bits zero
    str x22, [x1, #SY_ARR]
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret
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


// ===============================================================================
// p_snap / p_rewind -- arena-cursor snapshot for parser error recovery.
// Rust: a failed parse_statement drops its partial AST (Vec nodes freed);
// rewinding the bump cursors is the observably-identical arena equivalent.
// The lemma pool is NOT snapshotted: pool writes happen only during lexing.
// The symbol table is NOT snapshotted: symbols are only touched by the
// checker, which runs after the entire parse.
// p_snap  -> x0 = stmt_cur, x1 = op_cur, x2 = param_cur  (leaf, clobbers x3)
// p_rewind <- x0, x1, x2                                 (leaf, clobbers x3)
// ===============================================================================
.align 4
p_snap:
    adrp x3, stmt_cur@PAGE
    add x3, x3, stmt_cur@PAGEOFF
    ldr x0, [x3]
    adrp x3, op_cur@PAGE
    add x3, x3, op_cur@PAGEOFF
    ldr x1, [x3]
    adrp x3, param_cur@PAGE
    add x3, x3, param_cur@PAGEOFF
    ldr x2, [x3]
    ret

.align 4
p_rewind:
    adrp x3, stmt_cur@PAGE
    add x3, x3, stmt_cur@PAGEOFF
    str x0, [x3]
    adrp x3, op_cur@PAGE
    add x3, x3, op_cur@PAGEOFF
    str x1, [x3]
    adrp x3, param_cur@PAGE
    add x3, x3, param_cur@PAGEOFF
    str x2, [x3]
    ret

// ===============================================================================
// List pushers -- append x2 to a singly-linked list (head x0, tail x1).
// Out: x0 = head, x1 = tail. Leaf, clobbers flags only.
// ===============================================================================
.align 4
p_push_stmt:
    cbnz x0, 1f
    mov x0, x2
    mov x1, x2
    ret
1:  str x2, [x1, #ST_NEXT]
    mov x1, x2
    ret

.align 4
p_push_op:
    cbnz x0, 1f
    mov x0, x2
    mov x1, x2
    ret
1:  str x2, [x1, #OP_NEXT]
    mov x1, x2
    ret

.align 4
p_push_param:
    cbnz x0, 1f
    mov x0, x2
    mov x1, x2
    ret
1:  str x2, [x1, #PR_NEXT]
    mov x1, x2
    ret

// ===============================================================================
// mk_* -- typed node constructors (thin wrappers over the arena allocators).
// Allocators clobber x1-x4 only; constructors save inputs on the stack, so
// they are immune to allocator clobber-set changes.
// ===============================================================================

// -- mk_var -- In: x0 = name, x1 = len, w2 = scope. Out: x0 = O_VAR node --
.align 4
mk_var:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    stp x7, xzr, [sp, #-16]!
    mov x5, x0
    mov x6, x1
    mov w7, w2
    bl op_alloc
    mov w8, #O_VAR
    str w8, [x0]
    str w7, [x0, #4]                // scope
    str x5, [x0, #OP_A]             // name
    str x6, [x0, #OP_B]             // namelen
    ldp x7, xzr, [sp], #16
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_imm -- In: x0 = i64 value. Out: x0 = O_IMM node --
.align 4
mk_imm:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, xzr, [sp, #-16]!
    mov x5, x0
    bl op_alloc
    mov w8, #O_IMM
    str w8, [x0]
    str x5, [x0, #OP_A]             // value
    ldp x5, xzr, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_reg -- In: w0 = alias. Out: x0 = O_REG node --
.align 4
mk_reg:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, xzr, [sp, #-16]!
    mov w5, w0
    bl op_alloc
    mov w8, #O_REG
    str w8, [x0]
    str w5, [x0, #OP_A]             // alias (w; slot zeroed by alloc)
    ldp x5, xzr, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_phys -- In: x0 = name, x1 = len. Out: x0 = O_PHYS node --
.align 4
mk_phys:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    mov x5, x0
    mov x6, x1
    bl op_alloc
    mov w8, #O_PHYS
    str w8, [x0]
    str x5, [x0, #OP_A]
    str x6, [x0, #OP_B]
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_arg -- In: x0 = index. Out: x0 = O_ARG node --
.align 4
mk_arg:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, xzr, [sp, #-16]!
    mov x5, x0
    bl op_alloc
    mov w8, #O_ARG
    str w8, [x0]
    str x5, [x0, #OP_A]
    ldp x5, xzr, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_str -- In: x0 = text, x1 = len. Out: x0 = O_STR node (no stored ty) --
.align 4
mk_str:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    mov x5, x0
    mov x6, x1
    bl op_alloc
    mov w8, #O_STR
    str w8, [x0]
    str x5, [x0, #OP_A]
    str x6, [x0, #OP_B]
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_addr -- In: w0 = mode, x1 = target. Out: x0 = O_ADDR node --
.align 4
mk_addr:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    mov w5, w0
    mov x6, x1
    bl op_alloc
    mov w8, #O_ADDR
    str w8, [x0]
    str w5, [x0, #OP_A]             // mode
    str x6, [x0, #OP_B]             // target
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_exec -- In: w0 = op, x1 = operands head. Out: x0 = S_EXEC node --
.align 4
mk_exec:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    mov w5, w0
    mov x6, x1
    bl stmt_alloc
    mov w8, #S_EXEC
    str w8, [x0]
    str w5, [x0, #ST_A]             // op
    str x6, [x0, #ST_B]             // operands head
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_nop -- Out: x0 = S_NOP node --
.align 4
mk_nop:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    bl stmt_alloc
    mov w8, #S_NOP
    str w8, [x0]
    ldp x29, x30, [sp], #16
    ret

// -- mk_ret -- In: x0 = value operand or 0. Out: x0 = S_RET node --
.align 4
mk_ret:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, xzr, [sp, #-16]!
    mov x5, x0
    bl stmt_alloc
    mov w8, #S_RET
    str w8, [x0]
    str x5, [x0, #ST_A]             // value or 0
    ldp x5, xzr, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_cf -- In: w0 = kind, x1 = cond, x2 = body, x3 = else. Out: x0 = S_CF --
.align 4
mk_cf:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    stp x7, x8, [sp, #-16]!
    mov w5, w0
    mov x6, x1
    mov x7, x2
    mov x8, x3
    bl stmt_alloc
    mov w9, #S_CF
    str w9, [x0]
    str w5, [x0, #ST_A]             // kind
    str x6, [x0, #ST_B]             // condition (0 if none)
    str x7, [x0, #ST_C]             // body head
    str x8, [x0, #ST_D]             // else head
    ldp x7, x8, [sp], #16
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_asm -- In: x0 = text, x1 = len. Out: x0 = S_ASM node --
.align 4
mk_asm:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    mov x5, x0
    mov x6, x1
    bl stmt_alloc
    mov w8, #S_ASM
    str w8, [x0]
    str x5, [x0, #ST_A]
    str x6, [x0, #ST_B]
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_decl -- In: w0 = scope, w1 = ty, x2 = arr_size, x3 = size,
//    w4 = has_size, x5 = name, x6 = namelen. Out: x0 = S_DECL node --
.align 4
mk_decl:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    sub sp, sp, #64
    stp x5, x6, [sp]                // name, namelen (keep across alloc)
    str w0, [sp, #16]               // scope
    str w1, [sp, #20]               // ty
    stp x2, x3, [sp, #32]           // arr, size
    str w4, [sp, #48]               // has_size
    bl stmt_alloc
    mov w8, #S_DECL
    str w8, [x0]
    ldr w1, [sp, #16]               // scope
    ldr w2, [sp, #20]               // ty
    str w1, [x0, #ST_A]
    str w2, [x0, #ST_B]
    ldp x3, x4, [sp, #32]           // arr, size
    str x3, [x0, #ST_C]
    str x4, [x0, #ST_D]
    ldr w5, [sp, #48]
    str w5, [x0, #ST_E]
    ldp x6, x7, [sp]                // name, namelen
    str x6, [x0, #ST_F]
    str x7, [x0, #ST_G]
    add sp, sp, #64
    ldp x29, x30, [sp], #16
    ret

// -- mk_param -- In: w0 = ty, x1 = name, x2 = len. Out: x0 = param node --
.align 4
mk_param:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    stp x7, xzr, [sp, #-16]!
    mov w5, w0
    mov x6, x1
    mov x7, x2
    bl param_alloc
    str w5, [x0, #PR_TY]
    str x6, [x0, #PR_NAME]
    str x7, [x0, #PR_NAMELEN]
    ldp x7, xzr, [sp], #16
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- mk_func -- In: x0 = name, x1 = namelen, x2 = params head, x3 = count,
//    x4 = body head. Out: x0 = S_FUNC node --
.align 4
mk_func:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    stp x7, x8, [sp, #-16]!
    stp x9, xzr, [sp, #-16]!
    mov x5, x0
    mov x6, x1
    mov x7, x2
    mov x8, x3
    mov x9, x4
    bl stmt_alloc
    mov w10, #S_FUNC
    str w10, [x0]
    str x5, [x0, #ST_A]             // name
    str x6, [x0, #ST_B]             // namelen
    str x7, [x0, #ST_C]             // params head
    str x8, [x0, #ST_D]             // param count
    str x9, [x0, #ST_E]             // body head
    mov w10, #TYPE_VOID
    str w10, [x0, #ST_F]            // return_type: always Void (checker never sets)
    ldp x9, xzr, [sp], #16
    ldp x7, x8, [sp], #16
    ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret


// ===============================================================================
// Chunk 4b -- recursive descent over the token array, building arena AST.
// Globals: x19 = token index, x22 = token base, x23 = token count.
// Status convention: w0 = 0 ok / 1 error / 2 ok-and-Addressed (p_parse_operand
// only); x1 = node on ok. Catch sites snapshot arena cursors (p_snap) and
// rewind on error -- identical to Rust dropping the partial AST.
// ===============================================================================

// -- p_parse_program -- Out: x0 = statement list head (never fails) --
.align 4
p_parse_program:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    stp x28, xzr, [sp, #-16]!
    mov x24, #0                     // head
    mov x25, #0                     // tail
1:  bl p_is_at_end
    cbnz w0, 8f
    bl p_snap
    mov x26, x0
    mov x27, x1
    mov x28, x2
    bl p_parse_statement
    cbnz w0, 2f
    mov x2, x1
    mov x0, x24
    mov x1, x25
    bl p_push_stmt
    mov x24, x0
    mov x25, x1
    b 1b
2:  mov x0, x26
    mov x1, x27
    mov x2, x28
    bl p_rewind
    bl p_advance
    b 1b
8:  mov x0, x24
    ldp x28, xzr, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_parse_statement -- Out: w0 = 0/1, x1 = node --
.align 4
p_parse_statement:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    bl p_peek
    cbz x0, 91f                     // 'end of input'
    mov x24, x0
    ldr w1, [x24, #T_CAT]
    cmp w1, #CAT_OPERATION
    b.ne 1f
    ldr w0, [x24, #T_SUB]
    bl p_parse_execute
    b 9f
1:  cmp w1, #CAT_CONTROLFLOW
    b.ne 2f
    ldr w0, [x24, #T_SUB]
    cmp w0, #FLOW_FORLOOP
    b.ne 11f
    bl p_parse_for_loop
    b 9f
11: bl p_parse_control_flow
    b 9f
2:  cmp w1, #CAT_FUNCTIONDEF
    b.ne 3f
    bl p_parse_function_def
    b 9f
3:  cmp w1, #CAT_INLINEASM
    b.ne 4f
    bl p_parse_inline_assembly
    b 9f
4:  cmp w1, #CAT_SCOPE
    b.ne 5f
    bl p_parse_decl_or_operand
    b 9f
5:  cmp w1, #CAT_DATA
    b.ne 6f
    bl p_parse_decl_from_noun
    b 9f
6:  cmp w1, #CAT_LITERAL
    b.ne 7f
    bl p_parse_literal_statement
    b 9f
7:  // Ignored + catch-all (BlockEnd/Addressing/Register/PhysicalRegister/
    // TypeModifier/ExecModifier): skip one token, Nop
    bl p_advance
    bl mk_nop
    mov x1, x0
    mov w0, #0
    b 9f
91: mov w0, #1
9:  ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_parse_execute -- In: w0 = op. Out: w0 = 0/1, x1 = node --
.align 4
p_parse_execute:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    stp x28, xzr, [sp, #-16]!
    mov w24, w0                     // op
    bl p_advance                    // consume the verb
    cmp w24, #INS_RETURN
    b.eq 40f
    cmp w24, #INS_CALL
    b.eq 50f
    // -- general operand loop (with prev_was_addressed rule) --
    mov x25, #0                     // head
    mov x26, #0                     // tail
1:  bl p_is_at_end
    cbnz w0, 8f
    bl p_is_operand_start
    cbz w0, 8f
    cbz x26, 2f                     // no previous operand yet
    ldr w0, [x26]                   // prev_was_addressed?
    cmp w0, #O_ADDR
    b.ne 2f
    bl p_peek                       // non-null (is_operand_start was true)
    ldr w0, [x0, #T_CAT]
    cmp w0, #CAT_ADDRESSING
    b.ne 8f                         // Addressed not followed by Addressing -> stop
2:  bl p_parse_operand
    cbz w0, 3f
    cmp w0, #2
    b.ne 91f
3:  mov x2, x1
    mov x0, x25
    mov x1, x26
    bl p_push_op
    mov x25, x0
    mov x26, x1
    b 1b
8:  mov w0, w24
    mov x1, x25
    bl mk_exec
    mov x1, x0
    mov w0, #0
    b 9f
40: // -- Return: optional single operand --
    mov x25, #0                     // value = None
    bl p_is_at_end
    cbnz w0, 41f
    bl p_is_operand_start
    cbz w0, 41f
    bl p_parse_operand
    cbz w0, 42f
    cmp w0, #2
    b.ne 91f
42: mov x25, x1
41: mov x0, x25
    bl mk_ret
    mov x1, x0
    mov w0, #0
    b 9f
50: // -- Call: name operand (any token, no checks) then plain operand loop --
    mov x25, #0                     // head
    mov x26, #0                     // tail
    bl p_peek
    cbz x0, 51f
    ldr x2, [x0, #T_LEM]            // name: any category
    ldr x3, [x0, #T_LEMLEN]
    mov x0, x2
    mov x1, x3
    mov w2, #SCOPE_LOCAL
    bl mk_var
    mov x27, x0
    bl p_advance
    mov x2, x27
    mov x0, x25
    mov x1, x26
    bl p_push_op
    mov x25, x0
    mov x26, x1
51: bl p_is_at_end
    cbnz w0, 58f
    bl p_is_operand_start
    cbz w0, 58f
    bl p_parse_operand
    cbz w0, 52f
    cmp w0, #2
    b.ne 91f
52: mov x2, x1
    mov x0, x25
    mov x1, x26
    bl p_push_op
    mov x25, x0
    mov x26, x1
    b 51b
58: mov w0, w24
    mov x1, x25
    bl mk_exec
    mov x1, x0
    mov w0, #0
    b 9f
91: mov w0, #1
9:  ldp x28, xzr, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_parse_control_flow -- In: w0 = kind. Out: w0 = 0 (infallible), x1 = node --
.align 4
p_parse_control_flow:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x20, x21, [sp, #-16]!
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    stp x28, xzr, [sp, #-16]!
    sub sp, sp, #32                 // snapshot frame
    mov w24, w0                     // kind
    bl p_advance                    // consume the conjunction
    mov x25, #0                     // condition = None
    cmp w24, #FLOW_CONDITIONAL
    b.eq 1f
    cmp w24, #FLOW_LOOP
    b.ne 2f
1:  bl p_is_at_end
    cbnz w0, 2f
    bl p_peek                       // non-null
    ldr w0, [x0, #T_CAT]
    cmp w0, #CAT_BLOCKEND
    b.eq 2f
    // try: condition = parse_statement; Err -> None, NO advance (parser.rs:218)
    bl p_snap
    stp x0, x1, [sp]
    str x2, [sp, #16]
    bl p_parse_statement
    cbz w0, 11f
    ldp x0, x1, [sp]
    ldr x2, [sp, #16]
    bl p_rewind
    b 2f
11: mov x25, x1                     // condition node
2:  mov x26, #0                     // body head
    mov x27, #0                     // body tail
    mov x28, #0                     // else head
    mov x20, #0                     // else tail
    mov w21, #0                     // in_else
3:  bl p_is_at_end
    cbnz w0, 8f
    bl p_peek                       // non-null
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_BLOCKEND
    b.ne 31f
    bl p_advance
    b 8f
31: cmp w1, #CAT_CONTROLFLOW
    b.ne 4f
    ldr w2, [x0, #T_SUB]
    cmp w2, #FLOW_BRANCH
    b.ne 4f
    cbnz w21, 4f                    // second 'else' -> parse as statement
    bl p_advance
    mov w21, #1
    b 3b
4:  bl p_snap
    stp x0, x1, [sp]
    str x2, [sp, #16]
    bl p_parse_statement
    cbz w0, 5f
    ldp x0, x1, [sp]
    ldr x2, [sp, #16]
    bl p_rewind
    bl p_advance
    b 3b
5:  mov x2, x1
    cbz w21, 51f
    mov x0, x28
    mov x1, x20
    bl p_push_stmt
    mov x28, x0
    mov x20, x1
    b 3b
51: mov x0, x26
    mov x1, x27
    bl p_push_stmt
    mov x26, x0
    mov x27, x1
    b 3b
8:  mov w0, w24
    mov x1, x25
    mov x2, x26
    mov x3, x28
    bl mk_cf
    mov x1, x0
    mov w0, #0
    add sp, sp, #32
    ldp x28, xzr, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x20, x21, [sp], #16
    ldp x29, x30, [sp], #16
    ret


// -- p_parse_decl_or_operand -- Scope-led declaration. Out: w0 = 0/1, x1 = node --
// (modifiers loop elided: TypeModifier unreachable in raw mode -- header section D1)
.align 4
p_parse_decl_or_operand:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    stp x28, xzr, [sp, #-16]!
    bl p_peek                       // Scope token (dispatch guaranteed)
    ldr w24, [x0, #T_SUB]           // scope = Scope(sub)
    bl p_advance
    bl p_peek
    cbz x0, 91f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.eq 1f
    cmp w1, #CAT_REGISTER
    b.eq 1f
    b 91f                           // 'expected noun after scope'
1:  ldr x25, [x0, #T_LEM]           // first lemma (tentative name)
    ldr x26, [x0, #T_LEMLEN]
    mov x0, x25
    mov x1, x26
    bl noun_lookup                  // w0 = known-type-noun, w1 = ty
    mov w27, w0
    cbz w0, 11f
    mov w28, w1
    b 12f
11: mov w28, #TYPE_INT              // from_noun default
12: bl p_advance
    // known noun && next in (Data, Register) -> name = next token
    cbz w27, 2f
    bl p_peek
    cbz x0, 2f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.eq 13f
    cmp w1, #CAT_REGISTER
    b.eq 13f
    b 2f
13: ldr x25, [x0, #T_LEM]
    ldr x26, [x0, #T_LEMLEN]
    bl p_advance
2:  bl p_try_array_size             // w0 = found, x1 = size
    cbnz w0, 21f
    mov x1, #0                      // deterministic record when has_size = 0
21: mov w4, w0
    mov x3, x1
    mov w0, w24
    mov w1, w28
    mov x2, #0                      // scalar decl: arr_size = 0
    mov x5, x25
    mov x6, x26
    bl mk_decl
    mov x1, x0
    mov w0, #0
    b 9f
91: mov w0, #1
9:  ldp x28, xzr, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_parse_decl_from_noun -- Data-led declaration. Out: w0 = 0/1, x1 = node --
.align 4
p_parse_decl_from_noun:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    stp x28, xzr, [sp, #-16]!
    bl p_peek                       // Data token (dispatch guaranteed)
    ldr x24, [x0, #T_LEM]           // first lemma
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    // 'array' special form? (bytewise -- lemmas already lowercase)
    cmp x25, #5
    b.ne 30f
    mov x0, x24
    adrp x1, s_array_kw@PAGE
    add x1, x1, s_array_kw@PAGEOFF
    mov x2, #5
    bl mem_eq
    cbz w0, 30f
    // -- array path: size = 256 | Literal(usize unwrap_or 0); name required --
    mov x26, #256
    bl p_peek
    cbz x0, 1f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL            // category only -- any pos (Rust matches Literal)
    b.ne 1f
    ldr x1, [x0, #T_LEMLEN]
    ldr x0, [x0, #T_LEM]
    bl parse_usize_val
    cbz w0, 11f
    mov x26, x1
    b 12f
11: mov x26, #0                     // unwrap_or(0)
12: bl p_advance
1:  bl p_peek
    cbz x0, 91f                     // 'expected array name'
    ldr x27, [x0, #T_LEM]           // name: ANY token
    ldr x28, [x0, #T_LEMLEN]
    bl p_advance
    mov w0, #SCOPE_LOCAL
    mov w1, #TYPE_ARRAY
    mov x2, x26                     // arr_size
    mov x3, x26                     // size (always present on this path)
    mov w4, #1
    mov x5, x27
    mov x6, x28
    bl mk_decl
    mov x1, x0
    mov w0, #0
    b 9f
30: // -- normal path: ty = from_noun(first) -- NO known-noun gate here --
    mov x0, x24
    mov x1, x25
    bl p_from_noun
    mov w27, w0                     // ty
    bl p_peek
    cbz x0, 3f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.eq 31f
    cmp w1, #CAT_REGISTER
    b.eq 31f
    b 3f
31: ldr x24, [x0, #T_LEM]           // name = next token
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
3:  bl p_try_array_size
    cbnz w0, 32f
    mov x1, #0
32: mov w4, w0
    mov x3, x1
    mov w0, #SCOPE_LOCAL
    mov w1, w27
    mov x2, #0
    mov x5, x24
    mov x6, x25
    bl mk_decl
    mov x1, x0
    mov w0, #0
    b 9f
91: mov w0, #1
9:  ldp x28, xzr, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_parse_literal_statement -- Execute{Nop, [operand]} --
.align 4
p_parse_literal_statement:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    bl p_parse_operand
    cbnz w0, 9f                     // propagate err (never 2 on this path)
    mov x24, x1
    mov w0, #INS_NOP
    mov x1, x24
    bl mk_exec
    mov x1, x0
    mov w0, #0
9:  ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_parse_operand -- Out: w0 = 0 ok / 1 err / 2 ok-Addressed, x1 = node --
.align 4
p_parse_operand:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    sub sp, sp, #32                 // frame: [0]=name/lemma, [8]=len, [16]=aux
    bl p_peek
    cbz x0, 91f
    mov x24, x0
    ldr w25, [x24, #T_SUB]          // sub (mode/scope/alias)
    ldr w1, [x24, #T_CAT]
    cmp w1, #CAT_ADDRESSING
    b.eq 20f
    cmp w1, #CAT_SCOPE
    b.eq 30f
    cmp w1, #CAT_DATA
    b.eq 40f
    cmp w1, #CAT_REGISTER
    b.eq 50f
    cmp w1, #CAT_PHYSREG
    b.eq 60f
    cmp w1, #CAT_LITERAL
    b.eq 70f
    cmp w1, #CAT_CONTROLFLOW
    b.ne 91f
    cmp w25, #FLOW_SEQUENCE
    b.ne 91f
    bl p_advance                    // transparent Sequence grouping
    bl p_parse_operand              // propagate status verbatim (may be 2)
    b 9f
20: // -- Addressing: mode = sub, target = parse_operand() --
    bl p_advance
    bl p_parse_operand
    cmp w0, #1
    b.eq 91f                        // propagate err; 0/2 both accepted
    mov x24, x1                     // target (tok ptr dead after advance)
    mov w0, w25
    mov x1, x24
    bl mk_addr
    mov x1, x0
    mov w0, #2                      // ok-and-Addressed
    b 9f
30: // -- Scope: explicitly-scoped variable --
    bl p_advance
    bl p_peek
    cbz x0, 91f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_DATA
    b.ne 91f                        // 'expected noun after determiner'
    ldr x2, [x0, #T_LEM]
    ldr x3, [x0, #T_LEMLEN]
    stp x2, x3, [sp]
    bl p_advance
    ldp x0, x1, [sp]
    mov w2, w25                     // scope = sub
    bl mk_var
    mov x1, x0
    mov w0, #0
    b 9f
40: // -- Data: 'argument' special or plain Local variable --
    ldr x2, [x24, #T_LEM]
    ldr x3, [x24, #T_LEMLEN]
    stp x2, x3, [sp]                // name, len
    bl p_advance
    // eq_ignore_ascii_case(name, "argument") <=> mem_eq: lexer already folded
    // ASCII A-Z, and eq_ignore_ascii_case folds only ASCII (header section D6)
    cmp x3, #8
    b.ne 45f
    ldr x0, [sp]
    adrp x1, s_arg_kw@PAGE
    add x1, x1, s_arg_kw@PAGEOFF
    mov x2, #8
    bl mem_eq
    cbz w0, 45f
    bl p_peek
    cbz x0, 45f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL            // category only -- any pos
    b.ne 45f
    ldr x1, [x0, #T_LEMLEN]
    ldr x0, [x0, #T_LEM]
    bl parse_usize_val
    cbz w0, 41f
    str x1, [sp, #16]
    b 42f
41: str xzr, [sp, #16]              // unwrap_or(0)
42: bl p_advance
    ldr x0, [sp, #16]
    bl mk_arg
    mov x1, x0
    mov w0, #0
    b 9f
45: ldp x0, x1, [sp]
    mov w2, #SCOPE_LOCAL
    bl mk_var
    mov x1, x0
    mov w0, #0
    b 9f
50: // -- Register alias --
    bl p_advance
    mov w0, w25
    bl mk_reg
    mov x1, x0
    mov w0, #0
    b 9f
60: // -- Physical register: name = next token (any category) --
    bl p_advance
    bl p_peek
    cbz x0, 91f                     // "expected register name after 'register'"
    ldr x2, [x0, #T_LEM]
    ldr x3, [x0, #T_LEMLEN]
    stp x2, x3, [sp]
    bl p_advance
    ldp x0, x1, [sp]
    bl mk_phys
    mov x1, x0
    mov w0, #0
    b 9f
70: // -- Literal --
    ldr w1, [x24, #T_POS]
    cmp w1, #POS_STRING
    b.eq 75f
    ldr x2, [x24, #T_LEM]
    ldr x3, [x24, #T_LEMLEN]
    stp x2, x3, [sp]                // lemma, len
    bl p_advance
    ldr x3, [sp, #8]
    cmp x3, #4
    b.ne 71f
    ldr x0, [sp]
    adrp x1, s_true_kw@PAGE
    add x1, x1, s_true_kw@PAGEOFF
    mov x2, #4
    bl mem_eq
    cbz w0, 71f
    mov x0, #1
    bl mk_imm
    mov x1, x0
    mov w0, #0
    b 9f
71: ldr x3, [sp, #8]
    cmp x3, #5
    b.ne 72f
    ldr x0, [sp]
    adrp x1, s_false_kw@PAGE
    add x1, x1, s_false_kw@PAGEOFF
    mov x2, #5
    bl mem_eq
    cbz w0, 72f
    mov x0, #0
    bl mk_imm
    mov x1, x0
    mov w0, #0
    b 9f
72: ldp x0, x1, [sp]
    bl parse_i64_val                // w0 ok, x1 = value
    cbz w0, 73f
    mov x0, x1
    b 74f
73: mov x0, #0                      // unwrap_or(0)
74: bl mk_imm
    mov x1, x0
    mov w0, #0
    b 9f
75: // string literal (raw segment bytes -- checked BEFORE true/false)
    ldr x2, [x24, #T_LEM]
    ldr x3, [x24, #T_LEMLEN]
    stp x2, x3, [sp]
    bl p_advance
    ldp x0, x1, [sp]
    bl mk_str
    mov x1, x0
    mov w0, #0
    b 9f
91: mov w0, #1
9:  add sp, sp, #32
    ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_parse_inline_assembly -- Out: w0 = 0/1, x1 = node --
.align 4
p_parse_inline_assembly:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    bl p_advance
    bl p_peek
    cbz x0, 91f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 91f
    ldr w1, [x0, #T_POS]
    cmp w1, #POS_STRING
    b.ne 91f                        // "expected string after 'inline'"
    ldr x24, [x0, #T_LEM]
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    mov x0, x24
    mov x1, x25
    bl mk_asm
    mov x1, x0
    mov w0, #0
    b 9f
91: mov w0, #1
9:  ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- p_parse_function_def -- Out: w0 = 0/1, x1 = node --
.align 4
p_parse_function_def:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x20, x21, [sp, #-16]!
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    stp x28, xzr, [sp, #-16]!
    sub sp, sp, #48                 // [0..24) snapshot, [24] body head,
                                    // [32..48) type-lemma ptr/len
    bl p_advance                    // consume define/function
    bl p_peek
    cbz x0, 91f                     // 'expected function name'
    ldr x24, [x0, #T_LEM]           // name: ANY token
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    mov x26, #0                     // params head
    mov x27, #0                     // params tail
    mov x28, #0                     // count
    bl p_peek
    cbz x0, 50f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_ADDRESSING
    b.ne 50f
    ldr w1, [x0, #T_SUB]
    cmp w1, #ADDR_BY
    b.ne 50f
    bl p_advance
1:  bl p_peek
    cbz x0, 50f                     // EOF -> params done
    ldr w1, [x0, #T_CAT]
    ldr w2, [x0, #T_SUB]
    cmp w1, #CAT_ADDRESSING
    b.ne 2f
    cmp w2, #ADDR_BY
    b.ne 50f                        // addressing but not By -> done
    bl p_advance
    b 1b
2:  cmp w1, #CAT_DATA
    b.ne 50f
    ldr x20, [x0, #T_LEM]           // type_lemma
    ldr x21, [x0, #T_LEMLEN]
    stp x20, x21, [sp, #32]
    mov x0, x20
    mov x1, x21
    bl p_from_noun                  // w0 = param ty
    mov w21, w0
    bl p_advance
    bl p_peek
    cbz x0, 3f                      // lone noun -> (type_lemma, Int)
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_BLOCKEND
    b.eq 3f
    cmp w1, #CAT_CONTROLFLOW
    b.eq 3f
    cmp w1, #CAT_FUNCTIONDEF
    b.eq 3f
    cmp w1, #CAT_ADDRESSING
    b.eq 3f
    ldr x1, [x0, #T_LEM]            // param(name = next token, ty)
    ldr x2, [x0, #T_LEMLEN]
    mov w0, w21
    bl mk_param
    mov x20, x0
    bl p_advance
    mov x2, x20
    mov x0, x26
    mov x1, x27
    bl p_push_param
    mov x26, x0
    mov x27, x1
    add x28, x28, #1
    b 1b
3:  mov w0, #TYPE_INT               // lone noun -> (type_lemma, Int)
    ldp x1, x2, [sp, #32]
    bl mk_param
    mov x20, x0
    mov x2, x20
    mov x0, x26
    mov x1, x27
    bl p_push_param
    mov x26, x0
    mov x27, x1
    add x28, x28, #1
    b 1b
50: // -- body loop (BlockEnd terminates; errors skip one token) --
    str xzr, [sp, #24]              // body head
    mov x20, #0                     // body tail
51: bl p_is_at_end
    cbnz w0, 8f
    bl p_peek
    cbz x0, 8f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_BLOCKEND
    b.ne 52f
    bl p_advance
    b 8f
52: bl p_snap
    stp x0, x1, [sp]
    str x2, [sp, #16]
    bl p_parse_statement
    cbz w0, 53f
    ldp x0, x1, [sp]
    ldr x2, [sp, #16]
    bl p_rewind
    bl p_advance
    b 51b
53: mov x2, x1
    ldr x0, [sp, #24]
    mov x1, x20
    bl p_push_stmt
    str x0, [sp, #24]
    mov x20, x1
    b 51b
8:  mov x0, x24
    mov x1, x25
    mov x2, x26
    mov x3, x28
    ldr x4, [sp, #24]
    bl mk_func
    mov x1, x0
    mov w0, #0
9:  add sp, sp, #48
    ldp x28, xzr, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x20, x21, [sp], #16
    ldp x29, x30, [sp], #16
    ret
91: mov w0, #1
    b 9b

// -- p_parse_for_loop -- desugars to Sequence[Declare, Store, Loop{...}] --
// Out: w0 = 0/1, x1 = node
.align 4
p_parse_for_loop:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x20, x21, [sp, #-16]!
    stp x24, x25, [sp, #-16]!
    stp x26, x27, [sp, #-16]!
    stp x28, xzr, [sp, #-16]!
    sub sp, sp, #96                 // [0..24) snapshot; [24] declare; [32] store_init;
                                    // [40] condition; [48] add; [56] store_acc;
                                    // [64] while_loop; [72]/[80] op scratch
    bl p_advance                    // consume "for"
    bl p_peek
    cbz x0, 91f                     // 'expected variable name'
    ldr x24, [x0, #T_LEM]           // var name (any token)
    ldr x25, [x0, #T_LEMLEN]
    bl p_advance
    bl p_peek
    cbz x0, 1f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_ADDRESSING
    b.ne 1f
    bl p_advance
1:  // start value (optional literal, i64 unwrap_or 0)
    mov x26, #0
    bl p_peek
    cbz x0, 2f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 2f
    ldr x1, [x0, #T_LEMLEN]
    ldr x0, [x0, #T_LEM]
    bl parse_i64_val
    cbz w0, 11f
    mov x26, x1
    b 12f
11: mov x26, #0
12: bl p_advance
2:  bl p_peek
    cbz x0, 3f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_ADDRESSING
    b.ne 3f
    bl p_advance
3:  // end value (optional literal; Data/Register consumed then Err)
    mov x27, #0
    bl p_peek
    cbz x0, 4f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_LITERAL
    b.ne 31f
    ldr x1, [x0, #T_LEMLEN]
    ldr x0, [x0, #T_LEM]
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
    b.eq 34f
    b 4f
34: bl p_advance
    b 91f                           // 'for loop end must be literal'
4:  // body loop: BlockEnd or Operation(Halt) terminates
    mov x28, #0                     // body head
    mov x20, #0                     // body tail
5:  bl p_is_at_end
    cbnz w0, 60f
    bl p_peek
    cbz x0, 60f
    ldr w1, [x0, #T_CAT]
    cmp w1, #CAT_BLOCKEND
    b.ne 51f
    bl p_advance
    b 60f
51: cmp w1, #CAT_OPERATION
    b.ne 52f
    ldr w2, [x0, #T_SUB]
    cmp w2, #INS_HALT
    b.ne 52f
    bl p_advance
    b 60f
52: bl p_snap
    stp x0, x1, [sp]
    str x2, [sp, #16]
    bl p_parse_statement
    cbz w0, 53f
    ldp x0, x1, [sp]
    ldr x2, [sp, #16]
    bl p_rewind
    bl p_advance
    b 5b
53: mov x2, x1
    mov x0, x28
    mov x1, x20
    bl p_push_stmt
    mov x28, x0
    mov x20, x1
    b 5b
60: // -- desugar (parser.rs:814-899) --
    // declare: DECL Local Int var
    mov w0, #SCOPE_LOCAL
    mov w1, #TYPE_INT
    mov x2, #0
    mov x3, #0
    mov w4, #0
    mov x5, x24
    mov x6, x25
    bl mk_decl
    str x0, [sp, #24]
    // store_init: Store [IMM start, ADDR Into (VAR)]
    mov x0, x26
    bl mk_imm
    str x0, [sp, #72]
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl mk_var
    mov x1, x0
    mov w0, #ADDR_INTO
    bl mk_addr
    ldr x1, [sp, #72]               // imm (head)
    str x0, [x1, #OP_NEXT]          // imm.next = addr
    mov w0, #INS_STORE
    bl mk_exec
    str x0, [sp, #32]
    // condition: Less [VAR, IMM end]
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl mk_var
    str x0, [sp, #72]
    mov x0, x27
    bl mk_imm
    ldr x1, [sp, #72]               // var (head)
    str x0, [x1, #OP_NEXT]          // var.next = imm
    mov w0, #INS_LESS
    bl mk_exec
    str x0, [sp, #40]
    // add: Add [VAR, IMM 1]
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl mk_var
    str x0, [sp, #72]
    mov x0, #1
    bl mk_imm
    ldr x1, [sp, #72]
    str x0, [x1, #OP_NEXT]
    mov w0, #INS_ADD
    bl mk_exec
    str x0, [sp, #48]
    // store_acc: Store [REG Accumulator(0), ADDR Into (VAR)]
    mov w0, #0                      // REG Accumulator = 0
    bl mk_reg
    str x0, [sp, #72]
    mov x0, x24
    mov x1, x25
    mov w2, #SCOPE_LOCAL
    bl mk_var
    mov x1, x0
    mov w0, #ADDR_INTO
    bl mk_addr
    ldr x1, [sp, #72]               // reg (head)
    str x0, [x1, #OP_NEXT]          // reg.next = addr
    mov w0, #INS_STORE
    bl mk_exec
    str x0, [sp, #56]
    // while_body = parsed body ++ [add, store_acc]
    ldr x2, [sp, #48]
    mov x0, x28
    mov x1, x20
    bl p_push_stmt
    mov x28, x0
    mov x20, x1
    ldr x2, [sp, #56]
    mov x0, x28
    mov x1, x20
    bl p_push_stmt
    mov x28, x0
    // while_loop: CF Loop { cond, body, else = [] }
    mov w0, #FLOW_LOOP
    ldr x1, [sp, #40]
    mov x2, x28
    mov x3, #0
    bl mk_cf
    str x0, [sp, #64]
    // seq body = [declare, store_init, while_loop]
    mov x28, #0
    mov x20, #0
    ldr x2, [sp, #24]
    mov x0, x28
    mov x1, x20
    bl p_push_stmt
    mov x28, x0
    mov x20, x1
    ldr x2, [sp, #32]
    mov x0, x28
    mov x1, x20
    bl p_push_stmt
    mov x28, x0
    mov x20, x1
    ldr x2, [sp, #64]
    mov x0, x28
    mov x1, x20
    bl p_push_stmt
    mov x28, x0
    mov w0, #FLOW_SEQUENCE
    mov x1, #0
    mov x2, x28
    mov x3, #0
    bl mk_cf
    mov x1, x0
    mov w0, #0
    b 9f
91: mov w0, #1
9:  add sp, sp, #96
    ldp x28, xzr, [sp], #16
    ldp x26, x27, [sp], #16
    ldp x24, x25, [sp], #16
    ldp x20, x21, [sp], #16
    ldp x29, x30, [sp], #16
    ret


// ===============================================================================
// Chunk 5 -- typechecker.rs: sequential walk, in-place annotation.
// symbols: name -> (ty, arr) via sym_insert (insert-overwrites); never cleared
// -- declares inside loops/ifs and function params leak outward, faithfully.
// Rust Symbol.scope is stored-but-never-read: omitted (header section D3).
// ===============================================================================

// -- c_infer_imm -- typechecker.rs::infer_immediate_type --
// In: x0 = i64 value. Out: w0 = ty (Byte/Short/Int/Long). Leaf, clobbers x1,x2.
.align 4
c_infer_imm:
    add x1, x0, #128                // [-128,127] <=> val+128 <= 255 (unsigned)
    cmp x1, #255
    b.ls 1f
    add x1, x0, #32768              // [-32768,32767]
    mov x2, #65535
    cmp x1, x2
    b.ls 2f
    mov x2, #0x80000000
    add x1, x0, x2                  // [-2^31, 2^31-1]
    mov w2, #0xFFFFFFFF             // = x2 0x00000000FFFFFFFF (2^32-1)
    cmp x1, x2
    b.ls 3f
    mov w0, #TYPE_LONG
    ret
1:  mov w0, #TYPE_BYTE
    ret
2:  mov w0, #TYPE_SHORT
    ret
3:  mov w0, #TYPE_INT
    ret

// -- c_op_ty -- TypedOperand::ty(): StringLiteral reports Long --
// In: x0 = operand ptr (never null). Out: w0 = ty, x1 = arr. Leaf, clobbers w2.
.align 4
c_op_ty:
    ldr w2, [x0]
    cmp w2, #O_STR
    b.ne 1f
    mov w0, #TYPE_LONG
    mov x1, #0
    ret
1:  ldr x1, [x0, #OP_ARR]           // arr BEFORE ty: ldr w0 would clobber x0
    ldr w0, [x0, #OP_TY]
    ret

// -- c_infer_result -- typechecker.rs::infer_result_type --
// In: w0 = op, x1 = operands head (0 if none). Out: w0 = ty, x1 = arr.
.align 4
c_infer_result:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x5, x6, [sp, #-16]!
    mov w5, w0
    mov x6, x1
    // {Compare,Equal,Less,Greater,StrCmp} -> Boolean
    cmp w5, #INS_COMPARE
    b.eq 1f
    cmp w5, #INS_EQUAL
    b.eq 1f
    cmp w5, #INS_LESS
    b.eq 1f
    cmp w5, #INS_GREATER
    b.eq 1f
    cmp w5, #INS_STRCMP
    b.eq 1f
    // {AddressOf,StrLen} -> Long
    cmp w5, #INS_ADDRESSOF
    b.eq 2f
    cmp w5, #INS_STRLEN
    b.eq 2f
    // {Store,Push,Jump,JumpIf,Syscall,Halt,StrCopy,Nop} -> Void
    cmp w5, #INS_STORE
    b.eq 3f
    cmp w5, #INS_PUSH
    b.eq 3f
    cmp w5, #INS_JUMP
    b.eq 3f
    cmp w5, #INS_JUMPIF
    b.eq 3f
    cmp w5, #INS_SYSCALL
    b.eq 3f
    cmp w5, #INS_HALT
    b.eq 3f
    cmp w5, #INS_STRCOPY
    b.eq 3f
    cmp w5, #INS_NOP
    b.eq 3f
    // default: first operand ty, or Int when no operands
    cbz x6, 4f
    mov x0, x6
    bl c_op_ty                      // w0 = ty, x1 = arr
    b 9f
1:  mov w0, #TYPE_BOOLEAN
    mov x1, #0
    b 9f
2:  mov w0, #TYPE_LONG
    mov x1, #0
    b 9f
3:  mov w0, #TYPE_VOID
    mov x1, #0
    b 9f
4:  mov w0, #TYPE_INT
    mov x1, #0
9:  ldp x5, x6, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- c_check_op -- annotate one operand in place --
// In: x0 = operand ptr. Clobbers per AAPCS (saves x19-x21 used as locals).
.align 4
c_check_op:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, xzr, [sp, #-16]!
    mov x19, x0
    ldr w20, [x19]                  // tag
    cmp w20, #O_VAR
    b.eq 1f
    cmp w20, #O_IMM
    b.eq 2f
    cmp w20, #O_REG
    b.eq 3f
    cmp w20, #O_PHYS
    b.eq 4f
    cmp w20, #O_ARG
    b.eq 4f
    cmp w20, #O_STR
    b.eq 9f                         // no stored ty (ty() = Long at use site)
    cmp w20, #O_ADDR
    b.eq 6f
    b 9f                            // defensive: unknown tag passthrough
1:  // Variable: symbol hit -> (sym.ty, sym.arr); miss -> (from_noun, 0)
    ldr x0, [x19, #OP_A]
    ldr x1, [x19, #OP_B]
    bl sym_lookup                   // w0 found, w2 ty, x3 arr
    cbz w0, 11f
    str w2, [x19, #OP_TY]
    str x3, [x19, #OP_ARR]
    b 9f
11: ldr x0, [x19, #OP_A]
    ldr x1, [x19, #OP_B]
    bl p_from_noun
    str w0, [x19, #OP_TY]
    str xzr, [x19, #OP_ARR]
    b 9f
2:  // Immediate: infer_immediate_type(value)
    ldr x0, [x19, #OP_A]
    bl c_infer_imm
    str w0, [x19, #OP_TY]
    b 9f
3:  mov w0, #TYPE_INT               // Register -> Int
    str w0, [x19, #OP_TY]
    b 9f
4:  mov w0, #TYPE_LONG              // PhysicalRegister/Argument -> Long
    str w0, [x19, #OP_TY]
    b 9f
6:  // Addressed: check target, ty = target.ty()
    ldr x0, [x19, #OP_B]
    bl c_check_op
    ldr x0, [x19, #OP_B]
    bl c_op_ty
    str w0, [x19, #OP_TY]
    str x1, [x19, #OP_ARR]
9:  ldp x21, xzr, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- c_check_stmt -- annotate one statement in place --
.align 4
c_check_stmt:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, xzr, [sp, #-16]!
    mov x19, x0
    ldr w20, [x19]                  // tag
    cmp w20, #S_EXEC
    b.eq 1f
    cmp w20, #S_DECL
    b.eq 2f
    cmp w20, #S_CF
    b.eq 3f
    cmp w20, #S_RET
    b.eq 4f
    cmp w20, #S_FUNC
    b.eq 5f
    b 9f                            // S_ASM / S_NOP passthrough
1:  // Execute: check operands in list order, then infer_result_type
    ldr x21, [x19, #ST_B]           // ops cursor
11: cbz x21, 12f
    mov x0, x21
    bl c_check_op
    ldr x21, [x21, #OP_NEXT]
    b 11b
12: ldr w0, [x19, #ST_A]            // op
    ldr x1, [x19, #ST_B]            // ops head
    bl c_infer_result               // w0 = ty, x1 = arr
    str w0, [x19, #ST_C]
    str x1, [x19, #ST_D]
    b 9f
2:  // Declaration: symbols[name] = (ty, arr) -- insert overwrites
    ldr x0, [x19, #ST_F]            // name
    ldr x1, [x19, #ST_G]            // namelen
    ldr w2, [x19, #ST_B]            // ty
    ldr x3, [x19, #ST_C]            // arr
    bl sym_insert
    b 9f
3:  // ControlFlow: cond first, then body, then else (symbol effects leak)
    ldr x0, [x19, #ST_B]            // condition (0 if none)
    cbz x0, 31f
    bl c_check_stmt
31: ldr x21, [x19, #ST_C]           // body
32: cbz x21, 33f
    mov x0, x21
    bl c_check_stmt
    ldr x21, [x21, #ST_NEXT]
    b 32b
33: ldr x21, [x19, #ST_D]           // else
34: cbz x21, 9f
    mov x0, x21
    bl c_check_stmt
    ldr x21, [x21, #ST_NEXT]
    b 34b
4:  // Return: ty = value ? value.ty() : Void
    ldr x21, [x19, #ST_A]
    cbz x21, 41f
    mov x0, x21
    bl c_check_op
    mov x0, x21
    bl c_op_ty
    str w0, [x19, #ST_B]
    str x1, [x19, #ST_C]
    b 9f
41: mov w0, #TYPE_VOID
    str w0, [x19, #ST_B]
    b 9f
5:  // FunctionDef: params registered (Local) BEFORE body; leak after
    ldr x21, [x19, #ST_C]           // params cursor
51: cbz x21, 52f
    ldr x0, [x21, #PR_NAME]
    ldr x1, [x21, #PR_NAMELEN]
    ldr w2, [x21, #PR_TY]
    mov x3, #0
    bl sym_insert
    ldr x21, [x21, #PR_NEXT]
    b 51b
52: ldr x21, [x19, #ST_E]           // body
53: cbz x21, 9f
    mov x0, x21
    bl c_check_stmt
    ldr x21, [x21, #ST_NEXT]
    b 53b
9:  ldp x21, xzr, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- c_check_program -- typechecker.rs::check (infallible) --
// In: x0 = statement list head.
.align 4
c_check_program:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    mov x19, x0
1:  cbz x19, 9f
    mov x0, x19
    bl c_check_stmt
    ldr x19, [x19, #ST_NEXT]
    b 1b
9:  ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret


// ===============================================================================
// Chunk 6 -- canonical typed dump emitter.
// x20 = depth (global), x21 = output cursor (global), x19 = node (local).
// usize fields (ARG index, DECL size, Array(n)) print UNSIGNED -- Rust
// usize Display; i64 fields (IMM) print signed via itoa_append.
// ===============================================================================

// -- u64toa_append -- append x0 as UNSIGNED decimal to cursor x21 --
// (usize Display counterpart to itoa_append's i64). Clobbers x0-x6, x9 (leaf).
.align 4
u64toa_append:
    mov x9, x0
    sub sp, sp, #32
    mov x3, #0
    mov x4, #10
2:  udiv x5, x9, x4
    msub x6, x5, x4, x9
    add w6, w6, #'0'
    strb w6, [sp, x3]
    add x3, x3, #1
    mov x9, x5
    cbnz x9, 2b
3:  cbz x3, 4f
    sub x3, x3, #1
    ldrb w6, [sp, x3]
    strb w6, [x21], #1
    b 3b
4:  add sp, sp, #32
    ret

// -- e_u64 -- append x0 as unsigned decimal --
.align 4
e_u64:
    b u64toa_append

// -- t_emit_ty -- In: w0 = ty, x1 = arr. "09[<dec>]" for Array, else %02x --
.align 4
t_emit_ty:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x24, x25, [sp, #-16]!
    mov w24, w0
    mov x25, x1
    cmp w24, #TYPE_ARRAY
    b.eq 1f
    mov w0, w24
    bl e_hex2
    b 9f
1:  adrp x0, s_arr_open@PAGE
    add x0, x0, s_arr_open@PAGEOFF
    mov x1, #3
    bl e_bytes
    mov x0, x25
    bl e_u64
    adrp x0, s_arr_close@PAGE
    add x0, x0, s_arr_close@PAGEOFF
    mov x1, #1
    bl e_bytes
9:  ldp x24, x25, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- t_emit_op -- emit one typed operand at depth x20 --
.align 4
t_emit_op:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    mov x19, x0
    ldr w0, [x19]
    cmp w0, #O_VAR
    b.eq 1f
    cmp w0, #O_IMM
    b.eq 2f
    cmp w0, #O_REG
    b.eq 3f
    cmp w0, #O_PHYS
    b.eq 4f
    cmp w0, #O_ARG
    b.eq 5f
    cmp w0, #O_STR
    b.eq 6f
    cmp w0, #O_ADDR
    b.eq 7f
    b 9f                            // defensive
1:  // O VAR name=<raw> scope=<hh> ty=<ty>
    bl e_indent
    adrp x0, s_var@PAGE
    add x0, x0, s_var@PAGEOFF
    mov x1, #11
    bl e_bytes
    ldr x0, [x19, #OP_A]
    ldr x1, [x19, #OP_B]
    bl e_bytes
    adrp x0, s_scope@PAGE
    add x0, x0, s_scope@PAGEOFF
    mov x1, #7
    bl e_bytes
    ldr w0, [x19, #4]               // scope
    bl e_hex2
    b 8f
2:  // O IMM <i64> ty=<ty>
    bl e_indent
    adrp x0, s_imm@PAGE
    add x0, x0, s_imm@PAGEOFF
    mov x1, #6
    bl e_bytes
    ldr x0, [x19, #OP_A]
    bl e_i64
    b 8f
3:  // O REG <hh> ty=<ty>
    bl e_indent
    adrp x0, s_reg@PAGE
    add x0, x0, s_reg@PAGEOFF
    mov x1, #6
    bl e_bytes
    ldr w0, [x19, #OP_A]
    bl e_hex2
    b 8f
4:  // O PHYSREG <raw> ty=<ty>
    bl e_indent
    adrp x0, s_physreg@PAGE
    add x0, x0, s_physreg@PAGEOFF
    mov x1, #10
    bl e_bytes
    ldr x0, [x19, #OP_A]
    ldr x1, [x19, #OP_B]
    bl e_bytes
    b 8f
5:  // O ARG <usize> ty=<ty>
    bl e_indent
    adrp x0, s_arg@PAGE
    add x0, x0, s_arg@PAGEOFF
    mov x1, #6
    bl e_bytes
    ldr x0, [x19, #OP_A]
    bl e_u64
    b 8f
6:  // O STR <raw> ty=04  (StringLiteral: no stored ty; ty() = Long)
    bl e_indent
    adrp x0, s_str@PAGE
    add x0, x0, s_str@PAGEOFF
    mov x1, #6
    bl e_bytes
    ldr x0, [x19, #OP_A]
    ldr x1, [x19, #OP_B]
    bl e_bytes
    adrp x0, s_str_ty@PAGE
    add x0, x0, s_str_ty@PAGEOFF
    mov x1, #7
    bl e_bytes
    b 9f
7:  // O ADDR mode=<hh> ty=<ty>  + target at depth+1
    bl e_indent
    adrp x0, s_addr@PAGE
    add x0, x0, s_addr@PAGEOFF
    mov x1, #12
    bl e_bytes
    ldr w0, [x19, #OP_A]
    bl e_hex2
    bl 80f                          // " ty=" + ty + "\n"
    add x20, x20, #1
    ldr x0, [x19, #OP_B]
    bl t_emit_op
    sub x20, x20, #1
    b 9f
8:  // shared tail for VAR/IMM/REG/PHYSREG/ARG: " ty=" + ty + "\n"
    bl 80f
    b 9f
80: // (local subroutine via bl: shares x30 frame -- see e_hex2 pattern)
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    adrp x0, s_ty@PAGE
    add x0, x0, s_ty@PAGEOFF
    mov x1, #4
    bl e_bytes
    ldr w0, [x19, #OP_TY]
    ldr x1, [x19, #OP_ARR]
    bl t_emit_ty
    mov w0, #'\n'
    bl e_byte
    ldp x29, x30, [sp], #16
    ret
9:  ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// -- t_emit_stmt -- emit one typed statement at depth x20 --
.align 4
t_emit_stmt:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x24, x25, [sp, #-16]!
    mov x19, x0
    ldr w0, [x19]
    cmp w0, #S_EXEC
    b.eq 1f
    cmp w0, #S_DECL
    b.eq 2f
    cmp w0, #S_CF
    b.eq 3f
    cmp w0, #S_RET
    b.eq 4f
    cmp w0, #S_FUNC
    b.eq 5f
    cmp w0, #S_ASM
    b.eq 6f
    cmp w0, #S_NOP
    b.eq 7f
    b 9f                            // defensive
1:  // T EXEC op=<hh> ret=<ty>  + operands at depth+1
    bl e_indent
    adrp x0, s_texec@PAGE
    add x0, x0, s_texec@PAGEOFF
    mov x1, #10
    bl e_bytes
    ldr w0, [x19, #ST_A]
    bl e_hex2
    adrp x0, s_ret_ty@PAGE
    add x0, x0, s_ret_ty@PAGEOFF
    mov x1, #5
    bl e_bytes
    ldr w0, [x19, #ST_C]
    ldr x1, [x19, #ST_D]
    bl t_emit_ty
    mov w0, #'\n'
    bl e_byte
    add x20, x20, #1
    ldr x24, [x19, #ST_B]
11: cbz x24, 12f
    mov x0, x24
    bl t_emit_op
    ldr x24, [x24, #OP_NEXT]
    b 11b
12: sub x20, x20, #1
    b 9f
2:  // T DECL scope=<hh> ty=<ty> size=<dec|-> name=<raw>
    bl e_indent
    adrp x0, s_tdecl@PAGE
    add x0, x0, s_tdecl@PAGEOFF
    mov x1, #13
    bl e_bytes
    ldr w0, [x19, #ST_A]
    bl e_hex2
    adrp x0, s_ty@PAGE
    add x0, x0, s_ty@PAGEOFF
    mov x1, #4
    bl e_bytes
    ldr w0, [x19, #ST_B]
    ldr x1, [x19, #ST_C]
    bl t_emit_ty
    adrp x0, s_size@PAGE
    add x0, x0, s_size@PAGEOFF
    mov x1, #6
    bl e_bytes
    ldr w0, [x19, #ST_E]            // has_size
    cbz w0, 21f
    ldr x0, [x19, #ST_D]
    bl e_u64
    b 22f
21: mov w0, #'-'
    bl e_byte
22: adrp x0, s_name@PAGE
    add x0, x0, s_name@PAGEOFF
    mov x1, #6
    bl e_bytes
    ldr x0, [x19, #ST_F]
    ldr x1, [x19, #ST_G]
    bl e_bytes
    mov w0, #'\n'
    bl e_byte
    b 9f
3:  // T CF kind=<hh> [COND] BODY ELSE
    bl e_indent
    adrp x0, s_tcf@PAGE
    add x0, x0, s_tcf@PAGEOFF
    mov x1, #10
    bl e_bytes
    ldr w0, [x19, #ST_A]
    bl e_hex2
    mov w0, #'\n'
    bl e_byte
    ldr w0, [x19, #ST_A]
    cmp w0, #FLOW_CONDITIONAL
    b.eq 31f
    cmp w0, #FLOW_LOOP
    b.ne 34f
31: // COND section (Conditional/Loop only)
    add x20, x20, #1
    bl e_indent
    adrp x0, s_cond@PAGE
    add x0, x0, s_cond@PAGEOFF
    mov x1, #5
    bl e_bytes
    add x20, x20, #1
    ldr x0, [x19, #ST_B]
    cbz x0, 32f
    bl t_emit_stmt
    b 33f
32: bl e_indent
    adrp x0, s_dash_nl@PAGE
    add x0, x0, s_dash_nl@PAGEOFF
    mov x1, #2
    bl e_bytes
33: sub x20, x20, #2
34: // BODY section (always)
    add x20, x20, #1
    bl e_indent
    adrp x0, s_body@PAGE
    add x0, x0, s_body@PAGEOFF
    mov x1, #5
    bl e_bytes
    add x20, x20, #1
    ldr x24, [x19, #ST_C]
35: cbz x24, 36f
    mov x0, x24
    bl t_emit_stmt
    ldr x24, [x24, #ST_NEXT]
    b 35b
36: sub x20, x20, #2
    // ELSE section (always)
    add x20, x20, #1
    bl e_indent
    adrp x0, s_else@PAGE
    add x0, x0, s_else@PAGEOFF
    mov x1, #5
    bl e_bytes
    add x20, x20, #1
    ldr x24, [x19, #ST_D]
37: cbz x24, 38f
    mov x0, x24
    bl t_emit_stmt
    ldr x24, [x24, #ST_NEXT]
    b 37b
38: sub x20, x20, #2
    b 9f
4:  // T RET ty=<ty> [-]  + value operand at depth+1 when present
    bl e_indent
    adrp x0, s_tret@PAGE
    add x0, x0, s_tret@PAGEOFF
    mov x1, #9
    bl e_bytes
    ldr w0, [x19, #ST_B]
    ldr x1, [x19, #ST_C]
    bl t_emit_ty
    ldr x0, [x19, #ST_A]
    cbnz x0, 41f
    adrp x0, s_ret_dash@PAGE
    add x0, x0, s_ret_dash@PAGEOFF
    mov x1, #3
    bl e_bytes
    b 9f
41: mov w0, #'\n'
    bl e_byte
    add x20, x20, #1
    ldr x0, [x19, #ST_A]
    bl t_emit_op
    sub x20, x20, #1
    b 9f
5:  // T FUNCDEF name=<raw> ret=08 + PARAM lines + BODY section
    bl e_indent
    adrp x0, s_tfuncdef@PAGE
    add x0, x0, s_tfuncdef@PAGEOFF
    mov x1, #15
    bl e_bytes
    ldr x0, [x19, #ST_A]
    ldr x1, [x19, #ST_B]
    bl e_bytes
    adrp x0, s_ret_ty@PAGE
    add x0, x0, s_ret_ty@PAGEOFF
    mov x1, #5
    bl e_bytes
    ldr w0, [x19, #ST_F]            // return_type -- always Void
    mov x1, #0
    bl t_emit_ty
    mov w0, #'\n'
    bl e_byte
    add x20, x20, #1
    ldr x24, [x19, #ST_C]           // params
51: cbz x24, 52f
    bl e_indent
    adrp x0, s_param@PAGE
    add x0, x0, s_param@PAGEOFF
    mov x1, #11
    bl e_bytes
    ldr x0, [x24, #PR_NAME]
    ldr x1, [x24, #PR_NAMELEN]
    bl e_bytes
    adrp x0, s_ty@PAGE
    add x0, x0, s_ty@PAGEOFF
    mov x1, #4
    bl e_bytes
    ldr w0, [x24, #PR_TY]
    mov x1, #0
    bl t_emit_ty
    mov w0, #'\n'
    bl e_byte
    ldr x24, [x24, #PR_NEXT]
    b 51b
52: bl e_indent
    adrp x0, s_body@PAGE
    add x0, x0, s_body@PAGEOFF
    mov x1, #5
    bl e_bytes
    add x20, x20, #1
    ldr x24, [x19, #ST_E]
53: cbz x24, 54f
    mov x0, x24
    bl t_emit_stmt
    ldr x24, [x24, #ST_NEXT]
    b 53b
54: sub x20, x20, #2
    b 9f
6:  // T INLINEASM <raw>
    bl e_indent
    adrp x0, s_tasm@PAGE
    add x0, x0, s_tasm@PAGEOFF
    mov x1, #12
    bl e_bytes
    ldr x0, [x19, #ST_A]
    ldr x1, [x19, #ST_B]
    bl e_bytes
    mov w0, #'\n'
    bl e_byte
    b 9f
7:  // T NOP
    bl e_indent
    adrp x0, s_tnop@PAGE
    add x0, x0, s_tnop@PAGEOFF
    mov x1, #6
    bl e_bytes
9:  ldp x24, x25, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret


// ===============================================================================
// Chunk 7 -- run_pipeline (parse -> check -> emit -> write -> exit) and _main
// (fused lexer, verbatim from v4.1 with the tail call repointed).
// ===============================================================================

// -- run_pipeline -- compile_source_raw through phase 9, minus later stages --
// tokenize (done by _main) -> parse -> typechecker::check -> typed dump.
.align 4
run_pipeline:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!

    // token array geometry: x22 = base, x23 = count, x19 = index
    adrp x22, tok_array@PAGE
    add x22, x22, tok_array@PAGEOFF
    adrp x1, tok_cursor@PAGE
    add x1, x1, tok_cursor@PAGEOFF
    ldr x1, [x1]
    sub x1, x1, x22
    mov x2, #TOK_REC_SIZE
    udiv x23, x1, x2
    mov x19, #0

    // init arena cursors (BSS is zero-init -- same lesson as pool_cur in v4)
    adrp x1, stmt_arena@PAGE
    add x1, x1, stmt_arena@PAGEOFF
    adrp x2, stmt_cur@PAGE
    add x2, x2, stmt_cur@PAGEOFF
    str x1, [x2]
    adrp x1, op_arena@PAGE
    add x1, x1, op_arena@PAGEOFF
    adrp x2, op_cur@PAGE
    add x2, x2, op_cur@PAGEOFF
    str x1, [x2]
    adrp x1, param_arena@PAGE
    add x1, x1, param_arena@PAGEOFF
    adrp x2, param_cur@PAGE
    add x2, x2, param_cur@PAGEOFF
    str x1, [x2]

    bl p_parse_program              // x0 = statement list head
    mov x19, x0                     // keep (token index dead past this point)
    mov x0, x19
    bl c_check_program              // typechecker::check -- in-place, infallible

.ifdef MLX_EMIT_IR
    mov x0, x19
    b run_ir                       // alternate downstream stage; never returns
.endif

    // emit: x21 = out cursor, x20 = depth
    adrp x21, out_buf@PAGE
    add x21, x21, out_buf@PAGEOFF
    adrp x0, s_tprogram@PAGE
    add x0, x0, s_tprogram@PAGEOFF
    mov x1, #9
    bl e_bytes
    mov x20, #1                     // top-level statements at depth 1
1:  cbz x19, 8f
    mov x0, x19
    bl t_emit_stmt
    ldr x19, [x19, #ST_NEXT]
    b 1b
8:  // write(1, out_buf, x21 - out_buf)
    mov x0, #1
    adrp x1, out_buf@PAGE
    add x1, x1, out_buf@PAGEOFF
    mov x2, x21
    sub x2, x2, x1
    bl mlx_write_all
    mov x0, #0
    mov x16, #1                     // SYS_exit
    svc #0x80
.global _main
.align 4
_main:
.ifdef MLX_CLI
    b cli_main
.endif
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
    bl mlx_read_once

typed_input_ready:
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
92: bl run_pipeline                   // never returns (writes dump, exits)

.include "native_io.inc"
