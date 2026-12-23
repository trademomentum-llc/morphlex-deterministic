// Structured program emission and checked relocation of internal branches/calls.
.section __DATA,__bss
.align 3
flow_record_addresses: .zero IR_MAX_INSTRUCTIONS * 8
flow_fixups: .zero IR_MAX_INSTRUCTIONS * 32
flow_fixup_count: .zero 8
flow_record_count: .zero 8
.section __TEXT,__text,regular,pure_instructions
flow_codegen_begin:
    adrp x0, flow_record_count@PAGE
    str x22, [x0, flow_record_count@PAGEOFF]
    adrp x0, flow_current@PAGE
    str xzr, [x0, flow_current@PAGEOFF]
    adrp x21, out_buf@PAGE
    add x21, x21, out_buf@PAGEOFF
flow_codegen_function:
    bl flow_function
    mov x25, x0
    str x21, [x25, #FF_CODE]
    ldr x23, [x25, #FF_VREGS]
    lsl x24, x23, #3
    add x24, x24, #31             // align16(16 + 8*vregs)
    and x24, x24, #-16
    adrp x0, cg_spill_bytes@PAGE
    str x24, [x0, cg_spill_bytes@PAGEOFF]
    ldr x1, [x25, #FF_MEMORY]
    adrp x0, ir_memory_bytes@PAGE
    str x1, [x0, ir_memory_bytes@PAGEOFF]
    add x1, x1, #15
    and x1, x1, #-16
    adrp x0, cg_local_bytes@PAGE
    str x1, [x0, cg_local_bytes@PAGEOFF]
    add x24, x24, x1
    bl cg_prologue
    ldr x22, [x25, #FF_FIRST]
    ldr x20, [x25, #FF_COUNT]
    add x19, x28, x22, lsl #6
Lflow_codegen_record:
    cbz x20, Lflow_codegen_function_done
    adrp x0, flow_record_addresses@PAGE
    add x0, x0, flow_record_addresses@PAGEOFF
    str x21, [x0, x22, lsl #3]
    bl cg_instruction
    add x22, x22, #1
    add x19, x19, #64
    sub x20, x20, #1
    b Lflow_codegen_record
Lflow_codegen_function_done:
    adrp x0, flow_current@PAGE
    ldr x1, [x0, flow_current@PAGEOFF]
    add x1, x1, #1
    str x1, [x0, flow_current@PAGEOFF]
    adrp x2, flow_count@PAGE
    ldr x2, [x2, flow_count@PAGEOFF]
    cmp x1, x2
    b.lo flow_codegen_function
    adrp x19, flow_fixups@PAGE
    add x19, x19, flow_fixups@PAGEOFF
    adrp x20, flow_fixup_count@PAGE
    ldr x20, [x20, flow_fixup_count@PAGEOFF]
Lflow_patch_next:
    cbz x20, Lflow_codegen_done
    ldr x2, [x19, #16]
    ldr x1, [x19, #8]
    cbnz x2, Lflow_patch_function
    adrp x2, flow_record_count@PAGE
    ldr x2, [x2, flow_record_count@PAGEOFF]
    cmp x1, x2
    b.hs flow_error
    adrp x2, flow_record_addresses@PAGE
    add x2, x2, flow_record_addresses@PAGEOFF
    ldr x1, [x2, x1, lsl #3]
    b Lflow_patch_ready
Lflow_patch_function:
    adrp x2, flow_count@PAGE
    ldr x2, [x2, flow_count@PAGEOFF]
    cmp x1, x2
    b.hs flow_error
    adrp x2, flow_functions@PAGE
    add x2, x2, flow_functions@PAGEOFF
    add x2, x2, x1, lsl #7
    ldr x1, [x2, #FF_CODE]
Lflow_patch_ready:
    ldr x0, [x19]
    bl flow_patch
    add x19, x19, #32
    sub x20, x20, #1
    b Lflow_patch_next
Lflow_codegen_done:
.ifdef MLX_PACKAGE_EXECUTABLE
    b run_packager
.else
    b ir_flush
.endif

// Record a fixup at cursor x21: x0=target index, x1=0 record/1 function.
// The target encoder controls whether cursor points at instruction or rel32.
flow_add_fixup:
    adrp x2, flow_fixup_count@PAGE
    ldr x3, [x2, flow_fixup_count@PAGEOFF]
    cmp x3, #IR_MAX_INSTRUCTIONS
    b.hs ir_capacity_error
    adrp x4, flow_fixups@PAGE
    add x4, x4, flow_fixups@PAGEOFF
    add x4, x4, x3, lsl #5
    stp x21, x0, [x4]
    str x1, [x4, #16]
    add x3, x3, #1
    str x3, [x2, flow_fixup_count@PAGEOFF]
    ret
flow_patch:
    cg_select flow_a64_patch, flow_x64_patch
