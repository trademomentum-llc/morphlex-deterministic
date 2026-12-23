// Shared elf executable packaging, used by the stage and unified CLI.
.section __TEXT,__text,regular,pure_instructions
.align 2
run_elf_packager:
    adrp x19, out_buf@PAGE
    add x19, x19, out_buf@PAGEOFF
    sub x20, x21, x19
    add x22, x20, #1, lsl #12
    add x22, x22, #32
    mov x0, #OUT_SIZE
    cmp x22, x0
    b.hi pkg_overflow
    mov x0, #0x1020
    bl pkg_shift_body
    mov x21, x19
    cg_template Lelf_header, Lelf_header_end
    str x22, [x19, #96]              // p_filesz
    str x22, [x19, #104]             // p_memsz
    add x21, x19, #1, lsl #12
    cg_template Lelf_entry, Lelf_entry_end
    add x21, x19, x22
    b ir_flush

.section __TEXT,__const
.align 3
Lelf_header:
    .byte 0x7f,0x45,0x4c,0x46,2,1,1,0
    .quad 0
    .short 2, 62
    .long 1
    .quad 0x401000, 64, 0
    .long 0
    .short 64, 56, 2, 0, 0, 0
    .long 1, 5                       // PT_LOAD, PF_R | PF_X
    .quad 0, 0x400000, 0x400000, 0, 0, 4096
    .long 0x6474e551, 6              // PT_GNU_STACK, PF_R | PF_W
    .quad 0, 0, 0, 0, 0, 16
Lelf_header_end:
Lelf_entry:
    .byte 0xe8,0x1b,0,0,0            // call raw function at entry + 32
    .byte 0x48,0x89,0xc7             // mov rdi, rax
    .byte 0xb8,60,0,0,0              // mov eax, SYS_exit
    .byte 0x0f,0x05,0x0f,0x0b       // syscall; ud2
    .fill 15,1,0x90
Lelf_entry_end:
