// Shared in-buffer executable packaging. No allocation or external tool calls.
.section __TEXT,__text,regular,pure_instructions
.align 2
// x19=buffer, x20=raw length, x0=body offset. Copy backward for overlap,
// then clear the new prefix. Caller has checked the entire final file bound.
pkg_shift_body:
    add x2, x19, x20
    add x3, x2, x0
    mov x4, x20
Lpkg_move:
    cbz x4, Lpkg_moved
    ldrb w5, [x2, #-1]!
    strb w5, [x3, #-1]!
    sub x4, x4, #1
    b Lpkg_move
Lpkg_moved:
    mov x1, x0
    mov x0, x19
// x0=address, x1=length. Preserve all callee-saved registers.
pkg_zero:
    cbz x1, Lpkg_zero_done
    strb wzr, [x0], #1
    sub x1, x1, #1
    b pkg_zero
Lpkg_zero_done:
    ret

pkg_overflow:
    adrp x1, Lpkg_error@PAGE
    add x1, x1, Lpkg_error@PAGEOFF
    mov x2, #Lpkg_error_len
    b mlx_fatal
.section __TEXT,__const
Lpkg_error:
    .ascii "Executable output exceeds capacity\n"
.set Lpkg_error_len, . - Lpkg_error
