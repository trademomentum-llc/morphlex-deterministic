// AMEND-006 x86-64 fixed fragments; relative calls/branches are patched later.
.section __TEXT,__const
// cmpq $64, %r10; jb Ldepth_ok; ud2; Ldepth_ok:
flow_x64_depth: .byte 0x49, 0x83, 0xfa, 0x40, 0x72, 0x2, 0xf, 0xb
flow_x64_depth_end:
// movq $0, (%rsp); movq %r10, 8(%rsp)
flow_x64_metadata: .byte 0x48, 0xc7, 0x4, 0x24, 0x0, 0x0, 0x0, 0x0, 0x4c, 0x89, 0x54, 0x24, 0x8
flow_x64_metadata_end:
// movq 8(%rsp), %r10; addq $1, %r10
flow_x64_call_depth: .byte 0x4c, 0x8b, 0x54, 0x24, 0x8, 0x49, 0x83, 0xc2, 0x1
flow_x64_call_depth_end:
// testq %rax, %rax; .byte 0x75, 0x05
flow_x64_branch: .byte 0x48, 0x85, 0xc0, 0x75, 0x5
flow_x64_branch_end:
flow_x64_arg_regs: .byte 7, 6, 2, 1, 8, 9
flow_x64_setcc: .byte 0x95, 0x94, 0x9c, 0x9f
.section __TEXT,__text,regular,pure_instructions
flow_x64_entry:
    adrp x0, flow_mode@PAGE
    ldr x0, [x0, flow_mode@PAGEOFF]
    cbz x0, Lflow_x64_entry_leaf
    stp x29, x30, [sp, #-16]!
    adrp x0, flow_current@PAGE
    ldr x0, [x0, flow_current@PAGEOFF]
    cbnz x0, Lflow_x64_entry_depth
    cg_code 0xd2314d, 3          // XOR R10,R10
    b Lflow_x64_entry_metadata
Lflow_x64_entry_depth:
    cg_template flow_x64_depth, flow_x64_depth_end
Lflow_x64_entry_metadata:
    cg_template flow_x64_metadata, flow_x64_metadata_end
    bl flow_function
    ldr x15, [x0, #FF_ARGC]
    mov x14, #0
Lflow_x64_capture:
    cmp x14, x15
    b.hs Lflow_x64_entry_done
    adrp x0, flow_x64_arg_regs@PAGE
    add x0, x0, flow_x64_arg_regs@PAGEOFF
    ldrb w11, [x0, x14]
    mov w0, #0x48
    lsr x2, x11, #3
    orr w0, w0, w2, lsl #2
    bl e_byte
    mov w0, #0x89
    bl e_byte
    add x9, x14, #2
    lsl x9, x9, #3
    and x10, x11, #7
    lsl x10, x10, #3
    bl cg_x64_stack_operand
    add x14, x14, #1
    b Lflow_x64_capture
Lflow_x64_entry_done:
    ldp x29, x30, [sp], #16
Lflow_x64_entry_leaf:
    ret

flow_x64_instruction:
    stp x29, x30, [sp, #-16]!
    ldr x2, [x19]
    cmp x2, #13
    b.eq Lflow_x64_call
    cmp x2, #11
    b.eq Lflow_x64_jump
    ldp x0, x1, [x19, #32]
    mov x2, #0
    bl cg_x64_value
    ldr x2, [x19]
    cmp x2, #9
    b.eq Lflow_x64_compare
    cmp x2, #10
    b.eq Lflow_x64_branch
    cmp x2, #12
    b.eq Lflow_x64_return
    cg_code 0x24048948, 4        // MOV [RSP],RAX (implicit result)
    b Lflow_x64_instruction_done
Lflow_x64_return:
    bl cg_x64_epilogue
    b Lflow_x64_instruction_done
Lflow_x64_compare:
    ldp x0, x1, [x19, #48]
    mov x2, #1
    bl cg_x64_value
    cg_code 0xc83948, 3          // CMP RAX,RCX
    cg_code 0x0f, 1
    adrp x0, flow_x64_setcc@PAGE
    add x0, x0, flow_x64_setcc@PAGEOFF
    ldr x1, [x19, #16]
    ldrb w0, [x0, x1]
    bl e_byte
    cg_code 0xc0, 1
    cg_code 0xc0b60f48, 4        // MOVZX RAX,AL
    bl cg_x64_save
    b Lflow_x64_instruction_done
Lflow_x64_branch:
    cg_template flow_x64_branch, flow_x64_branch_end
Lflow_x64_jump:
    cg_code 0xe9, 1
    ldr x0, [x19, #8]
    mov x1, #0
    bl flow_add_fixup
    mov x0, #0
    bl cg_u32
    b Lflow_x64_instruction_done
Lflow_x64_call:
    ldr x16, [x19, #24]
    ldr x0, [x19, #32]
    mov x1, #96
    mul x0, x0, x1
    adrp x15, flow_call_args@PAGE
    add x15, x15, flow_call_args@PAGEOFF
    add x15, x15, x0
    mov x14, #0
Lflow_x64_call_arg:
    cmp x14, x16
    b.hs Lflow_x64_call_emit
    adrp x0, flow_x64_arg_regs@PAGE
    add x0, x0, flow_x64_arg_regs@PAGEOFF
    ldrb w2, [x0, x14]
    ldp x0, x1, [x15], #16
    bl cg_x64_value
    add x14, x14, #1
    b Lflow_x64_call_arg
Lflow_x64_call_emit:
    cg_template flow_x64_call_depth, flow_x64_call_depth_end
    cg_code 0xe8, 1
    ldr x0, [x19, #16]
    mov x1, #1
    bl flow_add_fixup
    mov x0, #0
    bl cg_u32
    bl cg_x64_save
Lflow_x64_instruction_done:
    ldp x29, x30, [sp], #16
    ret

// x0 points to rel32; relative base is the end of that four-byte field.
flow_x64_patch:
    add x2, x0, #4
    sub x1, x1, x2
    sxtw x2, w1
    cmp x1, x2
    b.ne flow_error
    str w1, [x0]
    ret
