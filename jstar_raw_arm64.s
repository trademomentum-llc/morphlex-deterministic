// ===============================================================================
// JStar Raw Tokenizer + Token Map -- ARM64 (Apple Silicon, macOS)
// ===============================================================================
// Port of jstar/mod.rs::tokenize_jstar_raw + jstar/token_map.rs::resolve.
//
// Pipeline: strip_comments -> string-literal segments -> hex preprocessing ->
// whitespace split -> classify (i64 number / word) -> synthesize TokenVector ->
// resolve -> TokenCategory.
//
// This is the SELF-HOSTING REFERENCE path: compiler.jstr tokenizes byte-by-byte
// and must produce the identical token stream (jstar/mod.rs:333-341).
//
// Output: one line per token, 7 hex32 fields:
//   id : lemma_id : pos : role : morph : category : sub
//
// Hash: FNV-1a 32-bit as BLAKE3-truncated-i32 stand-in (documented deviation;
// keyword table is precomputed with the same hash so lookups are consistent).
//
// AAPCS64. macOS BSD syscalls: read=3, write=4, exit=1 via x16 + svc #0x80.
// ===============================================================================

// --- POS discriminants (types.rs) ---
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

.equ INPUT_BUF_SIZE,    262144
// Hex-to-decimal expansion is less than 2x, including an i64 minus sign.
// Reserve for a single transformed token as long as the entire input.
.equ TOKEN_BUF_SIZE,    (2 * INPUT_BUF_SIZE)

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

hex_char:   .byte 0
colon:      .byte ':'
newline:    .byte '\n'
char_buf:   .byte 0

// ===============================================================================
// BSS
// ===============================================================================
.section __DATA,__bss
.align 4
input_buf:  .zero INPUT_BUF_SIZE
input_len:  .zero 8
token_buf:  .zero TOKEN_BUF_SIZE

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
// _fnv1a_nc -- FNV-1a over (ptr,len) skipping ',' bytes (Rust: clean = no commas)
// In:  x0 = ptr, x1 = len
// Out: w0 = hash
// Clobbers: x2, x3, x5, x6
// ===============================================================================
.align 4
_fnv1a_nc:
    mov w6, #0x9DC5
    movk w6, #0x811C, lsl #16
    cbz x1, 3f
    mov x2, #0
1:  ldrb w3, [x0, x2]
    cmp w3, #0x2C                   // ','
    b.eq 2f
    eor w6, w6, w3
    mov w5, #0x0193
    movk w5, #0x0100, lsl #16
    mul w6, w6, w5
2:  add x2, x2, #1
    cmp x2, x1
    b.lt 1b
3:  mov w0, w6
    ret

// ===============================================================================
// print_char -- write one byte to stdout
// In: w0 = byte
// Clobbers: x0, x1, x2, x16
// ===============================================================================
.align 4
print_char:
    adrp x1, char_buf@PAGE
    add x1, x1, char_buf@PAGEOFF
    strb w0, [x1]
    mov x0, #1
    mov x2, #1
    mov x16, #4                     // SYS_write
    svc #0x80
    ret

// ===============================================================================
// print_hex -- print a 32-bit value as 8 hex digits
// In: w0 = value
// Clobbers: x0-x5, x16 (preserves x19, x20)
// ===============================================================================
.align 4
print_hex:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!

    mov w19, w0
    mov w20, #8
1:  ror w19, w19, #28
    and w0, w19, #0xF
    cmp w0, #10
    b.lt 2f
    add w0, w0, #'a' - 10
    b 3f
2:  add w0, w0, #'0'
3:  adrp x1, hex_char@PAGE
    add x1, x1, hex_char@PAGEOFF
    strb w0, [x1]
    mov x0, #1
    adrp x1, hex_char@PAGE
    add x1, x1, hex_char@PAGEOFF
    mov x2, #1
    mov x16, #4
    svc #0x80
    subs w20, w20, #1
    b.ne 1b

    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// itoa_append -- append u64 value as i64-decimal to token_buf cursor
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
// Clobbers: x2-x9 (leaf)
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
// print_vec -- resolve + print one token line: id:lemma_id:pos:role:morph:cat:sub
// In: x24 = id, x25 = lemma_id, w26 = pos
// ===============================================================================
.align 4
print_vec:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!
    stp x27, x28, [sp, #-16]!

    mov w0, w24
    mov w1, w26
    bl resolve                      // w0 = cat, w1 = sub
    mov w27, w0
    mov w28, w1

    mov w0, w24
    bl print_hex
    mov w0, #':'
    bl print_char
    mov w0, w25
    bl print_hex
    mov w0, #':'
    bl print_char
    mov w0, w26
    bl print_hex
    mov w0, #':'
    bl print_char
    mov w0, #0                      // role = 0 (synthetic vectors)
    bl print_hex
    mov w0, #':'
    bl print_char
    mov w0, #0                      // morph = 0
    bl print_hex
    mov w0, #':'
    bl print_char
    mov w0, w27
    bl print_hex
    mov w0, #':'
    bl print_char
    mov w0, w28
    bl print_hex
    mov w0, #'\n'
    bl print_char

    ldp x27, x28, [sp], #16
    ldp x25, x26, [sp], #16
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// emit_string -- string literal segment: synthetic POS_STRING vector
// In: x0 = ptr, x1 = len
// ===============================================================================
.align 4
emit_string:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!

    bl _fnv1a_32                    // w0 = hash(text)
    mov x24, x0                     // id
    mov x25, x0                     // lemma_id
    mov w26, #POS_STRING
    bl print_vec

    ldp x25, x26, [sp], #16
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// ===============================================================================
// emit_token -- transform (lowercase + hex->decimal) then classify and print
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
    mov x21, x0                     // x21 = token start

    // classify: i64 after comma removal?
    mov x0, x21
    mov x1, x22
    bl parse_i64_clean              // w0 = 1 number / 0 word
    cbnz w0, 20f

    // -- word: id = lemma_id = fnv(transformed), POS_NOUN --
    mov x0, x21
    mov x1, x22
    bl _fnv1a_32
    mov x24, x0
    mov x25, x0
    mov w26, #POS_NOUN
    b 30f

20: // -- number: id = fnv(transformed), lemma_id = fnv(clean), POS_LITERAL --
    mov x0, x21
    mov x1, x22
    bl _fnv1a_32
    mov x24, x0
    mov x0, x21
    mov x1, x22
    bl _fnv1a_nc
    mov x25, x0
    mov w26, #POS_LITERAL

30: bl print_vec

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
92: mov x0, #0
    mov x16, #1                     // SYS_exit
    svc #0x80
