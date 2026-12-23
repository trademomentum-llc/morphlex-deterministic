// AArch64 encoder. Generated scratch registers: x9/x10/x11. Return: x0.
// Stack slots are indexed by the IR vreg, using the scaled unsigned imm12.
.section __TEXT,__const
.align 2
cg_arm_prologue:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
cg_arm_prologue_end:
cg_arm_epilogue:
    mov sp, x29
    ldp x29, x30, [sp], #16
    ret
cg_arm_epilogue_end:
cg_arm_divide:
    // SDIV itself does not trap for these cases; enforce the shared contract.
    cbnz x10, Lcg_arm_nonzero
    brk #0
Lcg_arm_nonzero:
    mov x11, #0x8000000000000000
    cmp x9, x11
    b.ne Lcg_arm_divide_ok
    cmn x10, #1
    b.ne Lcg_arm_divide_ok
    brk #0
Lcg_arm_divide_ok:
    sdiv x9, x9, x10
cg_arm_divide_end:

.section __TEXT,__text,regular,pure_instructions
cg_a64_prologue:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cg_template cg_arm_prologue, cg_arm_prologue_end
    // SUB SP,SP,#frame_high,LSL #12; SUB SP,SP,#frame_low.
    lsr w0, w24, #12
    lsl w0, w0, #10
    mov w2, #0xd1400000
    orr w0, w0, w2
    orr w0, w0, #0x3ff
    bl cg_u32
    and w0, w24, #0xfff
    lsl w0, w0, #10
    mov w2, #0xd1000000
    orr w0, w0, w2
    orr w0, w0, #0x3ff
    bl cg_u32
    bl flow_a64_entry
    bl cg_a64_zero_locals
    ldp x29, x30, [sp], #16
    ret

cg_a64_epilogue:
    adrp x0, cg_arm_epilogue@PAGE
    add x0, x0, cg_arm_epilogue@PAGEOFF
    adrp x1, cg_arm_epilogue_end@PAGE
    add x1, x1, cg_arm_epilogue_end@PAGEOFF
    sub x1, x1, x0
    b e_bytes

// (x0 kind, x1 payload, x2 target register). Values are always 64-bit.
cg_a64_value:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x9, x1
    mov w10, w2
    cbz x0, cg_arm_immediate
    cmp x0, #2
    b.eq Lcg_arm_acc_value
    mov x0, x9
    bl cg_slot
    b Lcg_arm_reg_slot
Lcg_arm_acc_value:
    mov x0, #0
Lcg_arm_reg_slot:
    lsl w0, w0, #10
    mov w2, #0xf9400000
    orr w0, w0, w2
    orr w0, w0, #0x3e0
    orr w0, w0, w10
    bl cg_u32
    b cg_arm_value_done
cg_arm_immediate:
    mov w11, #0
    mov w12, #0xd2800000           // MOVZ; subsequent halfwords use MOVK
cg_arm_halfword:
    and w0, w9, #0xffff
    lsl w0, w0, #5
    orr w0, w0, w12
    orr w0, w0, w11, lsl #21
    orr w0, w0, w10
    bl cg_u32
    lsr x9, x9, #16
    add w11, w11, #1
    mov w12, #0xf2800000
    cmp w11, #4
    b.lo cg_arm_halfword
cg_arm_value_done:
    ldp x29, x30, [sp], #16
    ret

cg_a64_instruction:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    ldr x2, [x19]
    cmp x2, #9
    b.lo Lcg_arm_not_flow
    bl flow_a64_instruction
    b cg_arm_instruction_done
Lcg_arm_not_flow:
    cmp x2, #3
    b.lo Lcg_a64_old_instruction
    bl cg_a64_memory
    b cg_arm_instruction_done
Lcg_a64_old_instruction:
    cmp x2, #2
    b.eq cg_arm_nop
    ldp x0, x1, [x19, #32]
    mov x2, #9
    bl cg_a64_value
    ldr x2, [x19]
    cbnz x2, cg_arm_negate
    ldp x0, x1, [x19, #48]
    mov x2, #10
    bl cg_a64_value
    ldr x2, [x19, #16]
    cbz x2, cg_arm_add
    cmp x2, #1
    b.eq cg_arm_subtract
    cmp x2, #2
    b.eq cg_arm_multiply
    cg_template cg_arm_divide, cg_arm_divide_end
    b cg_arm_store
cg_arm_add:
    cg_code 0x8b0a0129, 4          // ADD X9,X9,X10
    b cg_arm_store
cg_arm_subtract:
    cg_code 0xcb0a0129, 4          // SUB X9,X9,X10
    b cg_arm_store
cg_arm_multiply:
    cg_code 0x9b0a7d29, 4          // MUL X9,X9,X10
    b cg_arm_store
cg_arm_negate:
    cg_code 0xcb0903e9, 4          // NEG X9,X9
cg_arm_store:
    bl cg_a64_save
    b cg_arm_instruction_done
cg_arm_nop:
    cg_code 0xd503201f, 4
cg_arm_instruction_done:
    ldp x29, x30, [sp], #16
    ret

.include "jstar_memory_a64.inc"

// Store generated X9 in this record's result slot.
cg_a64_save:
    stp x29, x30, [sp, #-16]!
    ldr x0, [x19, #8]
    bl cg_slot
    lsl w0, w0, #10
    mov w2, #0xf9000000
    orr w0, w0, w2
    mov w2, #0x3e9
    orr w0, w0, w2
    bl cg_u32
    ldp x29, x30, [sp], #16
    ret
.include "jstar_flow_a64.inc"
