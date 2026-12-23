// Test-only driver for the shared native I/O helpers. native_support.py supplies
// an independent sequence of Darwin syscall outcomes and the helper body with
// its SVC sites redirected to mlx_test_syscall. Production binaries are intact.
// Actual successful transfers still use the kernel; failures/EINTR are injected.

.section __DATA,__data
.align 3
mlx_test_cursor: .quad 0
mlx_test_buffer: .ascii "abcdef00"

.section __TEXT,__text,regular,pure_instructions
.global _main
.align 4
_main:
    adrp x3, mlx_test_cursor@PAGE
    add x3, x3, mlx_test_cursor@PAGEOFF
    adrp x4, mlx_test_steps@PAGE
    add x4, x4, mlx_test_steps@PAGEOFF
    str x4, [x3]
    mov x19, #19
    mov x20, #20
    mov x21, #21
    mov x22, #22
    mov x29, #29
    adrp x1, mlx_test_buffer@PAGE
    add x1, x1, mlx_test_buffer@PAGEOFF
    mov x2, #MLX_PROBE_LENGTH
.if MLX_PROBE_READ
    mov x0, #0
    bl mlx_read_once
.else
    mov x0, #1
    bl mlx_write_all
.endif
    cmp x0, #MLX_PROBE_RESULT
    b.ne mlx_test_fail
    cmp x19, #19
    b.ne mlx_test_fail
    cmp x20, #20
    b.ne mlx_test_fail
    cmp x21, #21
    b.ne mlx_test_fail
    cmp x22, #22
    b.ne mlx_test_fail
    cmp x29, #29
    b.ne mlx_test_fail
    adrp x3, mlx_test_cursor@PAGE
    add x3, x3, mlx_test_cursor@PAGEOFF
    ldr x4, [x3]
    adrp x5, mlx_test_steps_end@PAGE
    add x5, x5, mlx_test_steps_end@PAGEOFF
    cmp x4, x5                     // every prescribed call occurred exactly once
    b.ne mlx_test_fail
.if MLX_PROBE_READ
    mov x2, x0
    mov x0, #1
    adrp x1, mlx_test_buffer@PAGE
    add x1, x1, mlx_test_buffer@PAGEOFF
    mov x16, #4
    svc #0x80                      // expose the read result for the Python test
    b.cs mlx_test_fail
.endif
    mov x0, #0
    mov x16, #1
    svc #0x80

mlx_test_syscall:
    cmp x16, #1
    b.eq mlx_test_real_syscall      // let a fatal helper exit reach the OS
    cmp x0, #2
    b.eq mlx_test_real_syscall      // diagnostics go to actual stderr
    adrp x3, mlx_test_cursor@PAGE
    add x3, x3, mlx_test_cursor@PAGEOFF
    ldr x4, [x3]
    adrp x5, mlx_test_steps_end@PAGE
    add x5, x5, mlx_test_steps_end@PAGEOFF
    cmp x4, x5
    b.hs mlx_test_fail              // unexpected retry or transfer
    ldr x6, [x4]                   // required syscall number
    cmp x16, x6
    b.ne mlx_test_fail
    sub x6, x6, #3                 // read fd 0 / write fd 1
    cmp x0, x6
    b.ne mlx_test_fail
    ldr x7, [x4, #8]               // expected buffer offset after partial writes
    adrp x11, mlx_test_buffer@PAGE
    add x11, x11, mlx_test_buffer@PAGEOFF
    add x11, x11, x7
    cmp x1, x11
    b.ne mlx_test_fail
    ldr x8, [x4, #16]              // remaining length must be restored on EINTR
    cmp x2, x8
    b.ne mlx_test_fail
    ldr x9, [x4, #24]              // returned byte count or positive errno
    ldr x10, [x4, #32]             // carry set for error
    add x4, x4, #40
    str x4, [x3]
    cbnz x10, mlx_test_error
    cbz x9, mlx_test_zero
    mov x2, x9                     // force a real, bounded partial transfer
    svc #0x80
    b.cs mlx_test_fail
    cmp x0, x9
    b.ne mlx_test_fail
    adds xzr, xzr, xzr             // clear carry after the assertion
    ret
mlx_test_error:
    mov x0, x9
    mov x1, #0                     // callers must reconstruct syscall arguments
    mov x2, #0
    cmp xzr, xzr                   // set carry: Darwin error convention
    ret
mlx_test_zero:
    mov x0, #0
    adds xzr, xzr, xzr             // EOF / zero progress, not a syscall error
    ret
mlx_test_real_syscall:
    svc #0x80
    ret
mlx_test_fail:
    mov x0, #97                    // fixture contract failure, never expected 2
    mov x16, #1
    svc #0x80
