// Shared macOS ARM64 I/O. Include from the repository root when assembling.
// Darwin BSD syscalls set carry on error and return a positive errno in x0.
// EINTR (4) is retried; all other failures exit 2 with best-effort stderr.
// Helpers follow AAPCS64 and preserve x19-x29 and the caller's return address.

.section __TEXT,__const
Lmlx_read_message:     .ascii "error: stdin read failed\n"
Lmlx_read_message_end:
Lmlx_write_message:    .ascii "error: stdout write failed\n"
Lmlx_write_message_end:
Lmlx_capacity_message: .ascii "error: token capacity exceeded\n"
Lmlx_capacity_message_end:

.section __TEXT,__text,regular,pure_instructions
.align 4
// x0 = fd, x1 = buffer, x2 = capacity; returns the one read's byte count in x0.
// A short successful read (including EOF) is final, preserving the CLI contract.
mlx_read_once:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    mov x19, x0
    mov x20, x1
    mov x21, x2
mlx_read_retry:
    mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x16, #3                     // SYS_read
    svc #0x80
    b.cc mlx_read_done
    cmp x0, #4                     // EINTR
    b.eq mlx_read_retry
    b mlx_read_error
mlx_read_done:
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

.align 4
// x0 = fd, x1 = buffer, x2 = length; returns the complete length in x0.
// Retry interrupted writes and advance past partial writes without duplicating.
mlx_write_all:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    mov x19, x0
    mov x20, x1
    mov x21, x2
    mov x22, x2
mlx_write_retry:
    cbz x21, mlx_write_done
    mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x16, #4                     // SYS_write
    svc #0x80
    b.cc mlx_write_progress
    cmp x0, #4                     // EINTR
    b.eq mlx_write_retry
    b mlx_write_error
mlx_write_progress:
    cbz x0, mlx_write_error         // no progress must not loop or claim success
    add x20, x20, x0
    sub x21, x21, x0
    b mlx_write_retry
mlx_write_done:
    mov x0, x22
    ldp x21, x22, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

mlx_read_error:
    adrp x1, Lmlx_read_message@PAGE
    add x1, x1, Lmlx_read_message@PAGEOFF
    mov x2, #(Lmlx_read_message_end - Lmlx_read_message)
    b mlx_fatal
mlx_write_error:
    adrp x1, Lmlx_write_message@PAGE
    add x1, x1, Lmlx_write_message@PAGEOFF
    mov x2, #(Lmlx_write_message_end - Lmlx_write_message)
    b mlx_fatal
mlx_capacity_error:
    adrp x1, Lmlx_capacity_message@PAGE
    add x1, x1, Lmlx_capacity_message@PAGEOFF
    mov x2, #(Lmlx_capacity_message_end - Lmlx_capacity_message)
mlx_fatal:
    // Do not recurse if stderr is also invalid; the failure exit is mandatory.
    mov x0, #2                     // stderr
    mov x16, #4                     // SYS_write
    svc #0x80
    mov x0, #2                     // failure status
    mov x16, #1                     // SYS_exit
    svc #0x80
