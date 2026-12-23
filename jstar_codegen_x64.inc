// x86-64 System V encoder. Generated scratch: RAX, RCX, RDX; return RAX.
.section __TEXT,__text,regular,pure_instructions
cg_x64_prologue:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cg_code 0xe5894855, 4         // PUSH RBP; MOV RBP,RSP
    cmp x24, #127
    b.hi cg_x64_large_frame
    cg_code 0xec8348, 3           // SUB RSP,imm8
    mov x0, x24
    bl e_byte
    b cg_x64_prologue_done
cg_x64_large_frame:
    cg_code 0xec8148, 3           // SUB RSP,imm32
    mov x0, x24
    bl cg_u32
cg_x64_prologue_done:
    bl flow_x64_entry
    bl cg_x64_zero_locals
    ldp x29, x30, [sp], #16
    ret

cg_x64_epilogue:
    mov x0, #0xc3c9              // LEAVE; RET
    mov x1, #2
    b cg_little_endian

// (x0 kind, x1 payload, x2 architectural register number 0..9).
cg_x64_value:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x9, x1
    mov x10, x2
    cbnz x0, cg_x64_register
    mov w0, #0x48
    lsr x2, x10, #3
    orr w0, w0, w2
    bl e_byte
    and w0, w10, #7
    add w0, w0, #0xb8           // MOVABS r64,imm64
    bl e_byte
    mov x0, x9
    bl cg_u64
    b cg_x64_value_done
cg_x64_register:
    cmp x0, #2
    b.eq Lcg_x64_acc_value
    mov x0, x9
    bl cg_slot
    b Lcg_x64_reg_slot
Lcg_x64_acc_value:
    mov x0, #0
Lcg_x64_reg_slot:
    lsl x9, x0, #3
    mov w0, #0x48
    lsr x2, x10, #3
    orr w0, w0, w2, lsl #2
    bl e_byte
    mov w0, #0x8b
    bl e_byte
    and x10, x10, #7
    lsl x10, x10, #3             // ModRM register field
    bl cg_x64_stack_operand
cg_x64_value_done:
    ldp x29, x30, [sp], #16
    ret

// x9=byte displacement, x10=ModRM register field. RSP always needs SIB 0x24.
cg_x64_stack_operand:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov w0, #4
    cbz x9, cg_x64_modrm
    mov w0, #0x44
    cmp x9, #127
    b.ls cg_x64_modrm
    mov w0, #0x84
cg_x64_modrm:
    orr w0, w0, w10
    bl e_byte
    mov w0, #0x24
    bl e_byte
    cbz x9, cg_x64_stack_done
    mov x0, x9
    cmp x9, #127
    b.hi cg_x64_disp32
    bl e_byte
    b cg_x64_stack_done
cg_x64_disp32:
    bl cg_u32
cg_x64_stack_done:
    ldp x29, x30, [sp], #16
    ret

cg_x64_instruction:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x2, [x19]
    cmp x2, #9
    b.lo Lcg_x64_not_flow
    bl flow_x64_instruction
    b cg_x64_instruction_done
Lcg_x64_not_flow:
    cmp x2, #3
    b.lo Lcg_x64_old_instruction
    bl cg_x64_memory
    b cg_x64_instruction_done
Lcg_x64_old_instruction:
    cmp x2, #2
    b.eq cg_x64_nop
    ldp x0, x1, [x19, #32]
    mov x2, #0
    bl cg_x64_value
    ldr x2, [x19]
    cbnz x2, cg_x64_negate
    ldp x0, x1, [x19, #48]
    mov x2, #1
    bl cg_x64_value
    ldr x2, [x19, #16]
    cbz x2, cg_x64_add
    cmp x2, #1
    b.eq cg_x64_subtract
    cmp x2, #2
    b.eq cg_x64_multiply
    cg_code 0xf9f7489948, 5       // CQO; IDIV RCX (traps on zero/overflow)
    b cg_x64_store
cg_x64_add:
    cg_code 0xc80148, 3           // ADD RAX,RCX
    b cg_x64_store
cg_x64_subtract:
    cg_code 0xc82948, 3           // SUB RAX,RCX
    b cg_x64_store
cg_x64_multiply:
    cg_code 0xc1af0f48, 4         // IMUL RAX,RCX
    b cg_x64_store
cg_x64_negate:
    cg_code 0xd8f748, 3           // NEG RAX
cg_x64_store:
    bl cg_x64_save
    b cg_x64_instruction_done
cg_x64_nop:
    cg_code 0x90, 1
cg_x64_instruction_done:
    ldp x29, x30, [sp], #16
    ret

.include "jstar_memory_x64.inc"

// Store generated RAX in this record's result slot.
cg_x64_save:
    stp x29, x30, [sp, #-16]!
    ldr x0, [x19, #8]
    bl cg_slot
    lsl x9, x0, #3
    mov x10, #0
    cg_code 0x8948, 2
    bl cg_x64_stack_operand
    ldp x29, x30, [sp], #16
    ret
.include "jstar_flow_x64.inc"
