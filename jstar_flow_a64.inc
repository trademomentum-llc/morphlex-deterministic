.section __TEXT,__const
.align 2
flow_arm_depth:
    cmp x8, #64
    b.lo Lflow_arm_depth_ok
    brk #0
Lflow_arm_depth_ok:
flow_arm_depth_end:
flow_arm_metadata:
    str xzr, [sp]
    str x8, [sp, #8]
flow_arm_metadata_end:
flow_arm_call_depth:
    ldr x8, [sp, #8]
    add x8, x8, #1
flow_arm_call_depth_end:
flow_arm_comparisons:
    cset x9, ne
    cset x9, eq
    cset x9, lt
    cset x9, gt
.section __TEXT,__text,regular,pure_instructions
flow_a64_entry:
    adrp x0, flow_mode@PAGE
    ldr x0, [x0, flow_mode@PAGEOFF]
    cbz x0, Lflow_arm_entry_leaf
    stp x29, x30, [sp, #-16]!
    adrp x0, flow_current@PAGE
    ldr x0, [x0, flow_current@PAGEOFF]
    cbnz x0, Lflow_arm_entry_depth
    cg_code 0xd2800008, 4        // MOVZ X8,#0
    b Lflow_arm_entry_metadata
Lflow_arm_entry_depth:
    cg_template flow_arm_depth, flow_arm_depth_end
Lflow_arm_entry_metadata:
    cg_template flow_arm_metadata, flow_arm_metadata_end
    bl flow_function
    ldr x15, [x0, #FF_ARGC]
    mov x14, #0
Lflow_arm_capture:
    cmp x14, x15
    b.hs Lflow_arm_entry_done
    add x0, x14, #2
    lsl w0, w0, #10
    mov w2, #0xf9000000
    orr w0, w0, w2
    orr w0, w0, #0x3e0
    orr w0, w0, w14
    bl cg_u32
    add x14, x14, #1
    b Lflow_arm_capture
Lflow_arm_entry_done:
    ldp x29, x30, [sp], #16
Lflow_arm_entry_leaf:
    ret

flow_a64_instruction:
    stp x29, x30, [sp, #-16]!
    ldr x2, [x19]
    cmp x2, #13
    b.eq Lflow_arm_call
    cmp x2, #11
    b.eq Lflow_arm_jump
    ldp x0, x1, [x19, #32]
    mov x2, #9
    bl cg_a64_value
    ldr x2, [x19]
    cmp x2, #9
    b.eq Lflow_arm_compare
    cmp x2, #10
    b.eq Lflow_arm_branch
    cmp x2, #12
    b.eq Lflow_arm_return
    cg_code 0xf90003e9, 4        // STR X9,[SP] (implicit result)
    b Lflow_arm_instruction_done
Lflow_arm_return:
    cg_code 0xaa0903e0, 4        // MOV X0,X9
    bl cg_a64_epilogue
    b Lflow_arm_instruction_done
Lflow_arm_compare:
    ldp x0, x1, [x19, #48]
    mov x2, #10
    bl cg_a64_value
    cg_code 0xeb0a013f, 4        // CMP X9,X10
    adrp x0, flow_arm_comparisons@PAGE
    add x0, x0, flow_arm_comparisons@PAGEOFF
    ldr x1, [x19, #16]
    ldr w0, [x0, x1, lsl #2]
    bl cg_u32
    bl cg_a64_save
    b Lflow_arm_instruction_done
Lflow_arm_branch:
    cg_code 0xb5000049, 4        // CBNZ X9,+8; B target (full branch range)
Lflow_arm_jump:
    ldr x0, [x19, #8]
    mov x1, #0
    bl flow_add_fixup
    cg_code 0x14000000, 4
    b Lflow_arm_instruction_done
Lflow_arm_call:
    ldr x16, [x19, #24]
    ldr x0, [x19, #32]
    mov x1, #96
    mul x0, x0, x1
    adrp x15, flow_call_args@PAGE
    add x15, x15, flow_call_args@PAGEOFF
    add x15, x15, x0
    mov x14, #0
Lflow_arm_call_arg:
    cmp x14, x16
    b.hs Lflow_arm_call_emit
    ldp x0, x1, [x15], #16
    mov x2, x14
    bl cg_a64_value
    add x14, x14, #1
    b Lflow_arm_call_arg
Lflow_arm_call_emit:
    cg_template flow_arm_call_depth, flow_arm_call_depth_end
    ldr x0, [x19, #16]
    mov x1, #1
    bl flow_add_fixup
    cg_code 0x94000000, 4
    cg_code 0xaa0003e9, 4        // MOV X9,X0
    bl cg_a64_save
Lflow_arm_instruction_done:
    ldp x29, x30, [sp], #16
    ret

// x0=instruction location, x1=destination. ARM branch offsets are words.
flow_a64_patch:
    sub x1, x1, x0
    tst x1, #3
    b.ne flow_error
    asr x1, x1, #2
    lsl x2, x1, #38
    asr x2, x2, #38
    cmp x1, x2
    b.ne flow_error
    and w1, w1, #0x3ffffff
    ldr w2, [x0]
    orr w1, w1, w2
    str w1, [x0]
    ret
