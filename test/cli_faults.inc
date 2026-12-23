// Test-only replacement for cli_syscall. Real transfers and filesystem effects
// remain real; injected Darwin errno/carry pairs exercise transaction failures.
.section __TEXT,__text,regular,pure_instructions
.align 2
cli_fault_syscall:
.if CLI_FAULT_KIND == 1
    cmp x16, #3
    b.ne Lcli_test_real
    cli_address x9, Lcli_test_counter
    ldr x10, [x9]
    add x11, x10, #1
    str x11, [x9]
    cbz x10, Lcli_test_interrupt
    cmp x10, #3
    b.hs Lcli_test_real
    mov x9, #7
    cmp x2, x9
    csel x2, x2, x9, lo
.elseif CLI_FAULT_KIND == 2
    cmp x16, #3
    b.eq Lcli_test_io_error
.elseif CLI_FAULT_KIND == 3
    cmp x16, #4
    b.ne Lcli_test_real
    ldr x9, [x28, #CLI_STAGE_FD]
    cmp x0, x9
    b.ne Lcli_test_real
    cli_address x9, Lcli_test_counter
    ldr x10, [x9]
    add x11, x10, #1
    str x11, [x9]
    cbz x10, Lcli_test_interrupt
    cmp x10, #3
    b.hs Lcli_test_real
    mov x9, #7
    cmp x2, x9
    csel x2, x2, x9, lo
.elseif CLI_FAULT_KIND == 4
    cmp x16, #4
    b.ne Lcli_test_real
    ldr x9, [x28, #CLI_STAGE_FD]
    cmp x0, x9
    b.ne Lcli_test_real
    mov x0, #0
    adds xzr, xzr, xzr
    ret
.elseif (CLI_FAULT_KIND == 5) || (CLI_FAULT_KIND == 12)
.if CLI_FAULT_KIND == 12
    cmp x16, #472
    b.eq Lcli_test_permission
.endif
    cmp x16, #4
    b.ne Lcli_test_real
    ldr x9, [x28, #CLI_STAGE_FD]
    cmp x0, x9
    b.ne Lcli_test_real
    cli_address x9, Lcli_test_counter
    ldr x10, [x9]
    cbnz x10, Lcli_test_no_space
    mov x10, #1
    str x10, [x9]
    mov x2, #8
.elseif CLI_FAULT_KIND == 6
    cmp x16, #124
    b.eq Lcli_test_permission
.elseif CLI_FAULT_KIND == 7
    cmp x16, #95
    b.eq Lcli_test_io_error
.elseif CLI_FAULT_KIND == 8
    cmp x16, #6
    b.ne Lcli_test_real
    ldr x9, [x28, #CLI_DIR_FD]
    tbnz x9, #63, Lcli_test_real
    cmp x0, x9
    b.ne Lcli_test_io_error
.elseif CLI_FAULT_KIND == 9
    cmp x16, #465
    b.eq Lcli_test_permission
.elseif CLI_FAULT_KIND == 10
    cmp x16, #463
    b.eq Lcli_test_permission
.elseif (CLI_FAULT_KIND == 11) || (CLI_FAULT_KIND == 14)
    cmp x16, #20
    b.eq Lcli_test_fixed_pid
.if CLI_FAULT_KIND == 14
    cmp x16, #463
    b.ne Lcli_test_real
    ldrb w9, [x1, #21]
    cmp w9, #'0'
    b.eq Lcli_test_permission
.endif
.elseif CLI_FAULT_KIND == 13
    cmp x16, #470
    b.eq Lcli_test_permission
.elseif CLI_FAULT_KIND == 15
    cmp x16, #6
    b.ne Lcli_test_real
    ldr x9, [x28, #CLI_DIR_FD]
    tbnz x9, #63, Lcli_test_io_error
.elseif CLI_FAULT_KIND == 16
    cmp x16, #339
    b.eq Lcli_test_io_error
.elseif CLI_FAULT_KIND == 17
    cmp x16, #3
    b.ne Lcli_test_real
    cmp x2, #1
    b.eq Lcli_test_io_error
.elseif CLI_FAULT_KIND == 18
    cmp x16, #463
    b.eq Lcli_test_exists
.endif
Lcli_test_real:
    svc #0x80
    ret
Lcli_test_interrupt:
    mov x0, #4
    b Lcli_test_error
Lcli_test_io_error:
    mov x0, #5
    b Lcli_test_error
Lcli_test_permission:
    mov x0, #13
    b Lcli_test_error
Lcli_test_no_space:
    mov x0, #28
    b Lcli_test_error
Lcli_test_exists:
    mov x0, #17
Lcli_test_error:
    cmp x0, x0                     // Darwin errors have carry set
    ret
Lcli_test_fixed_pid:
    movz w0, #0x5678
    movk w0, #0x1234, lsl #16
    adds xzr, xzr, xzr              // successful syscall has carry clear
    ret
.section __DATA,__data
.align 3
Lcli_test_counter: .quad 0
