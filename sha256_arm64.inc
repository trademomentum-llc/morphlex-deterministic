// Scalar SHA-256 (FIPS 180-4). Used only for Mach-O ad-hoc code-page hashes.
// x0=input, x1=byte length, x2=32-byte digest. Preserve x19..x30 and SP.
// No platform crypto calls, hardware extension requirement, or x18 use.
.section __TEXT,__text,regular,pure_instructions
.align 2
mlx_sha256:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!
    stp x27, x28, [sp, #-16]!
    sub sp, sp, #416
    mov x19, x0
    mov x20, x1
    mov x21, x2
    lsl x22, x1, #3
    mov x23, sp
    add x24, sp, #32
    adrp x0, Lsha_initial@PAGE
    add x0, x0, Lsha_initial@PAGEOFF
    ldp x1, x2, [x0]
    ldp x3, x4, [x0, #16]
    stp x1, x2, [x23]
    stp x3, x4, [x23, #16]
Lsha_blocks:
    cmp x20, #64
    b.lo Lsha_tail
    mov x0, x19
    bl Lsha_compress
    add x19, x19, #64
    sub x20, x20, #64
    b Lsha_blocks
Lsha_tail:
    add x0, sp, #288
    mov x1, #8
Lsha_clear_tail:
    stp xzr, xzr, [x0], #16
    subs x1, x1, #1
    b.ne Lsha_clear_tail
    add x0, sp, #288
    mov x1, #0
Lsha_tail_copy:
    cmp x1, x20
    b.eq Lsha_pad
    ldrb w2, [x19, x1]
    strb w2, [x0, x1]
    add x1, x1, #1
    b Lsha_tail_copy
Lsha_pad:
    mov w2, #0x80
    strb w2, [x0, x20]
    rev x2, x22
    cmp x20, #56
    b.hs Lsha_two_blocks
    str x2, [x0, #56]
    bl Lsha_compress
    b Lsha_finish
Lsha_two_blocks:
    str x2, [x0, #120]
    bl Lsha_compress
    add x0, sp, #352
    bl Lsha_compress
Lsha_finish:
    mov x0, #0
Lsha_digest:
    ldr w1, [x23, x0]
    rev w1, w1
    str w1, [x21, x0]
    add x0, x0, #4
    cmp x0, #32
    b.ne Lsha_digest
    add sp, sp, #416
    ldp x27, x28, [sp], #16
    ldp x25, x26, [sp], #16
    ldp x23, x24, [sp], #16
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// Internal compression of one 64-byte block. x23=H, x24=W; no nested calls.
Lsha_compress:
    mov x28, x0
    mov x27, #0
Lsha_load_words:
    ldr w0, [x28, x27]
    rev w0, w0
    str w0, [x24, x27]
    add x27, x27, #4
    cmp x27, #64
    b.ne Lsha_load_words
Lsha_expand:
    add x25, x24, x27
    ldur w0, [x25, #-60]             // W[t-15]
    ror w1, w0, #7
    eor w1, w1, w0, ror #18
    eor w1, w1, w0, lsr #3
    ldur w0, [x25, #-8]              // W[t-2]
    ror w2, w0, #17
    eor w2, w2, w0, ror #19
    eor w2, w2, w0, lsr #10
    ldur w0, [x25, #-64]
    ldur w3, [x25, #-28]
    add w0, w0, w1
    add w0, w0, w2
    add w0, w0, w3
    str w0, [x25]
    add x27, x27, #4
    cmp x27, #256
    b.ne Lsha_expand
    ldp w8, w9, [x23]
    ldp w10, w11, [x23, #8]
    ldp w12, w13, [x23, #16]
    ldp w14, w15, [x23, #24]
    adrp x26, Lsha_constants@PAGE
    add x26, x26, Lsha_constants@PAGEOFF
    mov x27, #0
Lsha_round:
    ror w0, w12, #6
    eor w0, w0, w12, ror #11
    eor w0, w0, w12, ror #25
    and w1, w12, w13
    bic w2, w14, w12
    eor w1, w1, w2
    add w16, w15, w0
    add w16, w16, w1
    ldr w0, [x26, x27]
    ldr w1, [x24, x27]
    add w16, w16, w0
    add w16, w16, w1
    ror w0, w8, #2
    eor w0, w0, w8, ror #13
    eor w0, w0, w8, ror #22
    and w1, w8, w9
    and w2, w8, w10
    and w3, w9, w10
    eor w1, w1, w2
    eor w1, w1, w3
    add w17, w0, w1
    mov w15, w14
    mov w14, w13
    mov w13, w12
    add w12, w11, w16
    mov w11, w10
    mov w10, w9
    mov w9, w8
    add w8, w16, w17
    add x27, x27, #4
    cmp x27, #256
    b.ne Lsha_round
    ldp w0, w1, [x23]
    add w8, w8, w0
    add w9, w9, w1
    stp w8, w9, [x23]
    ldp w0, w1, [x23, #8]
    add w10, w10, w0
    add w11, w11, w1
    stp w10, w11, [x23, #8]
    ldp w0, w1, [x23, #16]
    add w12, w12, w0
    add w13, w13, w1
    stp w12, w13, [x23, #16]
    ldp w0, w1, [x23, #24]
    add w14, w14, w0
    add w15, w15, w1
    stp w14, w15, [x23, #24]
    ret

.section __TEXT,__const
.align 2
Lsha_initial:
    .long 0x6a09e667,0xbb67ae85,0x3c6ef372,0xa54ff53a
    .long 0x510e527f,0x9b05688c,0x1f83d9ab,0x5be0cd19
Lsha_constants:
    .long 0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5
    .long 0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5
    .long 0xd807aa98,0x12835b01,0x243185be,0x550c7dc3
    .long 0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174
    .long 0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc
    .long 0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da
    .long 0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7
    .long 0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967
    .long 0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13
    .long 0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85
    .long 0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3
    .long 0xd192e819,0xd6990624,0xf40e3585,0x106aa070
    .long 0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5
    .long 0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3
    .long 0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208
    .long 0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2
