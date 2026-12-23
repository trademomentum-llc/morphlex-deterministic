// ARM64 local arena: generated scratch x9..x15, all caller-saved.
.section __TEXT,__const
.align 2
cgm_arm_zero:
    add x9, sp, x9
Lcgm_arm_zero_loop:
    stp xzr, xzr, [x9], #16
    subs x10, x10, #1
    b.ne Lcgm_arm_zero_loop
cgm_arm_zero_end:
cgm_arm_named:
    cmp x10, x11
    b.lo Lcgm_arm_named_ok
    brk #0
Lcgm_arm_named_ok:
    lsl x10, x10, x14
    add x9, sp, x9
    add x9, x9, x10
cgm_arm_named_end:
cgm_arm_pointer:
    add x12, sp, x12
    cmp x10, x13
    b.hs Lcgm_arm_ptr_trap
    lsl x10, x10, x14
    adds x9, x9, x10
    b.cs Lcgm_arm_ptr_trap
    cmp x9, x12
    b.lo Lcgm_arm_ptr_trap
    sub x10, x9, x12
    cmp x10, x11
    b.ls Lcgm_arm_ptr_ok
Lcgm_arm_ptr_trap:
    brk #0
Lcgm_arm_ptr_ok:
cgm_arm_pointer_end:
cgm_arm_load_bool:
    ldrb w9, [x9]
    cmp x9, #0
    cset x9, ne
cgm_arm_load_bool_end:
cgm_arm_store_bool:
    cmp x15, #0
    cset x15, ne
    strb w15, [x9]
cgm_arm_store_bool_end:
// Signed byte/short/int, full-width long, and unsigned char.
cgm_arm_loads: .word 0x39800129, 0x79800129, 0xb9800129, 0xf9400129, 0x79400129
cgm_arm_stores: .word 0x3900012f, 0x7900012f, 0xb900012f, 0xf900012f, 0x7900012f

.section __TEXT,__text,regular,pure_instructions
cg_a64_zero_locals:
    stp x29, x30, [sp, #-16]!
    adrp x0, cg_local_bytes@PAGE
    ldr x1, [x0, cg_local_bytes@PAGEOFF]
    cbz x1, cgm_arm_zero_done
    lsr x1, x1, #4
    mov x0, #0
    mov x2, #10
    bl cg_a64_value
    adrp x0, cg_spill_bytes@PAGE
    ldr x1, [x0, cg_spill_bytes@PAGEOFF]
    mov x0, #0
    mov x2, #9
    bl cg_a64_value
    cg_template cgm_arm_zero, cgm_arm_zero_end
cgm_arm_zero_done:
    ldp x29, x30, [sp], #16
    ret

cg_a64_memory:
    cmp x2, #3
    b.eq cgm_arm_done_leaf
    stp x29, x30, [sp, #-16]!
    // Host x14..x17 survive cg_a64_value and emitters.
    mov x17, x2
    ldr x14, [x19, #24]
    mov x0, x14
    bl ir_type_width
    mov x16, x0
    cmp x17, #7
    b.hs cgm_arm_indirect
    ldr x0, [x19, #16]
    cmp x17, #5
    b.ne cgm_arm_object
    ldr x0, [x19, #8]
cgm_arm_object:
    adrp x15, ir_locals@PAGE
    add x15, x15, ir_locals@PAGEOFF
    add x15, x15, x0, lsl #6
    ldp x0, x1, [x19, #32]
    mov x2, #10
    bl cg_a64_value
    ldr x1, [x15, #24]
    mov x0, #0
    mov x2, #11
    bl cg_a64_value
    ldr x1, [x15, #32]
    adrp x0, cg_spill_bytes@PAGE
    ldr x0, [x0, cg_spill_bytes@PAGEOFF]
    add x1, x1, x0
    mov x0, #0
    mov x2, #9
    bl cg_a64_value
    bl cgm_arm_scale
    cg_template cgm_arm_named, cgm_arm_named_end
    b cgm_arm_access
cgm_arm_indirect:
    adrp x0, ir_memory_bytes@PAGE
    ldr x15, [x0, ir_memory_bytes@PAGEOFF]
    cmp x15, x16
    b.hs Lcgm_arm_arena_fits
    cg_code 0xd4200000, 4
    b cgm_arm_done
Lcgm_arm_arena_fits:
    ldp x0, x1, [x19, #32]
    mov x2, #9
    bl cg_a64_value
    ldp x0, x1, [x19, #48]
    mov x2, #10
    bl cg_a64_value
    adrp x0, cg_spill_bytes@PAGE
    ldr x1, [x0, cg_spill_bytes@PAGEOFF]
    mov x0, #0
    mov x2, #12
    bl cg_a64_value
    adrp x0, ir_memory_bytes@PAGE
    ldr x15, [x0, ir_memory_bytes@PAGEOFF]
    subs x1, x15, x16
    csel x1, x1, xzr, hs
    mov x0, #0
    mov x2, #11
    bl cg_a64_value
    bl cg_memory_index_limit
    mov x0, #0
    mov x2, #13
    bl cg_a64_value
    bl cgm_arm_scale
    cg_template cgm_arm_pointer, cgm_arm_pointer_end
cgm_arm_access:
    cmp x17, #6
    b.eq cgm_arm_save
    cmp x17, #5
    b.eq cgm_arm_store_value
    cmp x17, #8
    b.eq cgm_arm_store_pointer_value
    cbz x14, cgm_arm_bool_load
    bl cgm_arm_type_index
    adrp x1, cgm_arm_loads@PAGE
    add x1, x1, cgm_arm_loads@PAGEOFF
    ldr w0, [x1, x0, lsl #2]
    bl cg_u32
    b cgm_arm_save
cgm_arm_bool_load:
    cg_template cgm_arm_load_bool, cgm_arm_load_bool_end
cgm_arm_save:
    bl cg_a64_save
    b cgm_arm_done
cgm_arm_store_value:
    ldp x0, x1, [x19, #48]
    b cgm_arm_store_emit
cgm_arm_store_pointer_value:
    ldp x0, x1, [x19, #8]
cgm_arm_store_emit:
    mov x2, #15
    bl cg_a64_value
    cbz x14, cgm_arm_bool_store
    bl cgm_arm_type_index
    adrp x1, cgm_arm_stores@PAGE
    add x1, x1, cgm_arm_stores@PAGEOFF
    ldr w0, [x1, x0, lsl #2]
    bl cg_u32
    b cgm_arm_done
cgm_arm_bool_store:
    cg_template cgm_arm_store_bool, cgm_arm_store_bool_end
cgm_arm_done:
    ldp x29, x30, [sp], #16
cgm_arm_done_leaf:
    ret
cgm_arm_type_index:
    sub x0, x14, #1
    cmp x14, #7
    mov x1, #4
    csel x0, x1, x0, eq
    ret
cgm_arm_scale:
    // log2(width), width is one of 1,2,4,8.
    clz x1, x16
    mov x0, #63
    sub x1, x0, x1
    mov x0, #0
    mov x2, #14
    b cg_a64_value
