// Execute generated function bytes, check preserved state, write the full result.
.text
.globl _main
.align 2
_main:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    // Poison the largest possible generated frame; zero-init must be observable.
    sub x9, sp, #32, lsl #12
    mov x10, #0x5555555555555555
    mov x11, #8192
Lpoison_stack:
    stp x10, x10, [x9], #16
    subs x11, x11, #1
    b.ne Lpoison_stack
    mov x19, sp
    mov x20, #20
    mov x21, #21
    mov x22, #22
    mov x23, #23
    mov x24, #24
    mov x25, #25
    mov x26, #26
    mov x27, #27
    mov x28, #28
    bl generated_code
    mov x9, sp
    cmp x9, x19
    b.ne abi_failure
    cmp x29, x19
    b.ne abi_failure
    cmp x20, #20
    b.ne abi_failure
    cmp x21, #21
    b.ne abi_failure
    cmp x22, #22
    b.ne abi_failure
    cmp x23, #23
    b.ne abi_failure
    cmp x24, #24
    b.ne abi_failure
    cmp x25, #25
    b.ne abi_failure
    cmp x26, #26
    b.ne abi_failure
    cmp x27, #27
    b.ne abi_failure
    cmp x28, #28
    b.ne abi_failure
    sub sp, sp, #16
    str x0, [sp]
    mov x0, #1
    mov x1, sp
    mov x2, #8
    bl mlx_write_all
    mov x0, #0
    b fixture_exit
abi_failure:
    mov x0, #99
fixture_exit:
    mov x16, #1
    svc #0x80
.include "native_io.inc"
