// Test-only BIOS boot sector: enter long mode, call code at 1 MiB, report RAX.
// No OS, filesystem, networking, C runtime, or external guest image is involved.
.code16
Lboot_start:
    cli
    cld
    xorw %ax, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movw $0x7c00, %sp
    inb $0x92, %al
    orb $2, %al
    outb %al, $0x92
    // Clear three page-table pages; prepare the identity mapping.
    xorl %eax, %eax
    movw $0x1000, %di
    movw $3072, %cx
    rep stosl
    movl $0x2003, 0x1000
    movl $0x3003, 0x2000
    // Identity-map 16 MiB; the call stack has room for bounded recursion.
    movw $0x3000, %di
    movw $8, %cx
    movl $0x83, %eax
Lmap_pages:
    stosl
    addw $4, %di
    addl $0x200000, %eax
    loop Lmap_pages
    lgdt (Lgdt_pointer - Lboot_start + 0x7c00)
    movl %cr4, %eax
    orl $0x20, %eax
    movl %eax, %cr4
    movl $0x1000, %eax
    movl %eax, %cr3
    movl $0xc0000080, %ecx
    rdmsr
    orl $0x101, %eax             // Long mode and SYSCALL enabled.
    wrmsr
    movl %cr0, %eax
    orl $0x80000001, %eax
    movl %eax, %cr0
    // Operand-size-overridden far jump to the 64-bit code selector.
    .byte 0x66, 0xea
    .long Llong_mode - Lboot_start + 0x7c00
    .word 8
.code64
Llong_mode:
    movw $16, %ax
    movw %ax, %ds
    movw %ax, %es
    movw %ax, %ss
    movq $0xf00000, %rsp
    // Poison 128 KiB below the stack top, including the maximum local frame.
    movq $0xee0000, %rdi
    movl $16384, %ecx
    movabsq $0xa5a5a5a5a5a5a5a5, %rax
    rep stosq
.ifdef MLX_ELF_INPUT
    // Test-only Linux SYS_exit adapter. QEMU itself loads the ELF segments.
    movl $0xc0000081, %ecx       // STAR: SYSCALL CS=8, SS=16.
    xorl %eax, %eax
    movl $8, %edx
    wrmsr
    movl $0xc0000082, %ecx       // LSTAR: exit service below.
    movl $(Lelf_syscall - Lboot_start + 0x7c00), %eax
    xorl %edx, %edx
    wrmsr
    movl $0xc0000084, %ecx       // FMASK: keep interrupts disabled.
    movl $0x200, %eax
    wrmsr
    movq $MLX_ELF_ENTRY, %rax
    jmpq *%rax
Lelf_syscall:
    cmpq $60, %rax
    jne Lboot_failure
    movzbl %dil, %eax            // Linux process status is the low eight bits.
.else
    movq $19, %rbx
    movq $29, %rbp
    movq $12, %r12
    movq $13, %r13
    movq $14, %r14
    movq $15, %r15
    movq $0x100000, %rax
    callq *%rax
    cmpq $0xf00000, %rsp
    jne Lboot_failure
    cmpq $19, %rbx
    jne Lboot_failure
    cmpq $29, %rbp
    jne Lboot_failure
    cmpq $12, %r12
    jne Lboot_failure
    cmpq $13, %r13
    jne Lboot_failure
    cmpq $14, %r14
    jne Lboot_failure
    cmpq $15, %r15
    jne Lboot_failure
.endif
    movw $0xe9, %dx
    movl $8, %ecx
Lboot_output:
    outb %al, %dx
    shrq $8, %rax
    loop Lboot_output
    movb $0x10, %al               // isa-debug-exit returns (0x10 << 1) | 1.
    jmp Lboot_exit
Lboot_failure:
    movb $0x11, %al
Lboot_exit:
    movw $0xf4, %dx
    outb %al, %dx
    hlt
    jmp Lboot_exit
.align 3
Lgdt:
    .quad 0
    .quad 0x00af9a000000ffff
    .quad 0x00cf92000000ffff
Lgdt_pointer:
    .word 23
    .long Lgdt - Lboot_start + 0x7c00
.org 510
    .word 0xaa55
