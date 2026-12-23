// Shared macho executable packaging, used by the stage and unified CLI.
.section __TEXT,__text,regular,pure_instructions
.align 2
run_macho_packager:
    adrp x19, out_buf@PAGE
    add x19, x19, out_buf@PAGEOFF
    sub x20, x21, x19
    // x22=page-aligned text size, x23=hash slots, x24=signature size,
    // x25=total file size. Every size is bounded before moving any bytes.
    add x22, x20, #4, lsl #12
    add x22, x22, #16
    mov x0, #0x3fff
    add x22, x22, x0
    and x22, x22, #-16384
    lsr x23, x22, #12
    lsl x24, x23, #5
    add x24, x24, #124
    add x25, x22, x24
    mov x0, #OUT_SIZE
    cmp x25, x0
    b.hi pkg_overflow
    mov x0, #0x4010
    bl pkg_shift_body
    mov x21, x19
    cg_template Lmacho_header, Lmacho_header_end
    add x21, x19, #4, lsl #12
    cg_template Lmacho_entry, Lmacho_entry_end
    add x0, x21, x20
    add x1, x19, x25
    sub x1, x1, x0
    bl pkg_zero

    str x22, [x19, #136]             // __TEXT vmsize / filesize
    str x22, [x19, #152]
    add x0, x20, #16
    str x0, [x19, #216]              // __text section size
    mov x0, #0x100000000
    add x0, x0, x22
    str x0, [x19, #280]              // __LINKEDIT vmaddr
    mov x0, #0x3fff
    add x0, x24, x0
    and x0, x0, #-16384
    str x0, [x19, #288]
    str x22, [x19, #296]
    str x24, [x19, #304]
    str w22, [x19, #472]             // LC_CODE_SIGNATURE
    str w24, [x19, #476]

    add x21, x19, x22
    mov x26, x21                    // SuperBlob base
    cg_template Lmacho_signature, Lmacho_signature_end
    rev w0, w24
    str w0, [x26, #4]
    sub w0, w24, #20
    rev w0, w0
    str w0, [x26, #24]              // CodeDirectory length
    rev w0, w23
    str w0, [x26, #48]              // number of code slots
    rev w0, w22
    str w0, [x26, #52]              // codeLimit
    rev x0, x22
    stur x0, [x26, #92]             // execSegLimit (BE, unaligned)
    mov x27, x19
    mov x28, x23
Lmacho_hash_page:
    mov x0, x27
    mov x1, #4096
    mov x2, x21
    bl mlx_sha256
    add x27, x27, #1, lsl #12
    add x21, x21, #32
    subs x28, x28, #1
    b.ne Lmacho_hash_page
    b ir_flush

.section __TEXT,__const
.align 3
Lmacho_header:
    .long 0xfeedfacf, 0x100000c, 0, 2, 8, 448, 0x200085, 0
    .long 0x19, 72
    .asciz "__PAGEZERO"
    .space 5
    .quad 0, 0x100000000, 0, 0
    .long 0, 0, 0, 0
    .long 0x19, 152
    .asciz "__TEXT"
    .space 9
    .quad 0x100000000, 0, 0, 0
    .long 5, 5, 1, 0
    .asciz "__text"
    .space 9
    .asciz "__TEXT"
    .space 9
    .quad 0x100004000, 0
    .long 0x4000, 2, 0, 0, 0x80000400, 0, 0, 0
    .long 0x19, 72
    .asciz "__LINKEDIT"
    .space 5
    .quad 0, 0, 0, 0
    .long 1, 1, 0, 0
    .long 0xe, 32, 12
    .asciz "/usr/lib/dyld"
    .space 6
    .long 0xc, 56, 24, 0, 0x10000, 0x10000
    .asciz "/usr/lib/libSystem.B.dylib"
    .space 5
    .long 0x80000028, 24
    .quad 0x4000, 0
    .long 0x32, 24, 1, 0xb0000, 0xb0000, 0
    .long 0x1d, 16, 0, 0
Lmacho_header_end:
Lmacho_entry:
    .long 0x94000004, 0xd2800030, 0xd4001001, 0xd4200000
Lmacho_entry_end:
// Big-endian embedded SuperBlob and version 0x20400 CodeDirectory.
Lmacho_signature:
    .byte 0xfa,0xde,0x0c,0xc0, 0,0,0,0, 0,0,0,1, 0,0,0,0, 0,0,0,20
    .byte 0xfa,0xde,0x0c,0x02, 0,0,0,0, 0,2,4,0, 0,2,0,2
    .byte 0,0,0,104, 0,0,0,88, 0,0,0,0, 0,0,0,0, 0,0,0,0
    .byte 32,2,0,12
    .space 16                       // spare2, scatterOffset, teamOffset, spare3
    .quad 0, 0, 0                   // codeLimit64, execSegBase, execSegLimit
    .byte 0,0,0,0,0,0,0,1           // main executable
    .asciz "jasterish"
    .space 6
Lmacho_signature_end:
