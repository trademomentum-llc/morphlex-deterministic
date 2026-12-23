// x86-64 local arena templates. Generated registers RAX/RCX/RDX/RDI.
.section __TEXT,__const
// xorq %rax, %rax; cld; rep stosq
cgm_x64_zero: .byte 0x48, 0x31, 0xc0, 0xfc, 0xf3, 0x48, 0xab
cgm_x64_zero_end:
// cmpq %rdx, %rcx; jb Lbound_ok; ud2; Lbound_ok:
cgm_x64_bound: .byte 0x48, 0x39, 0xd1, 0x72, 0x2, 0xf, 0xb
cgm_x64_bound_end:
// addq %rcx, %rax; jnc Ladd_ok; ud2; Ladd_ok:
cgm_x64_add_checked: .byte 0x48, 0x1, 0xc8, 0x73, 0x2, 0xf, 0xb
cgm_x64_add_checked_end:
// cmpq %rcx, %rax; jb Lrange_trap; movq %rax, %rdi; subq %rcx, %rdi; cmpq %rdx, %rdi; jbe Lrange_ok; Lrange_trap:; ud2; Lrange_ok:
cgm_x64_range: .byte 0x48, 0x39, 0xc8, 0x72, 0xb, 0x48, 0x89, 0xc7, 0x48, 0x29, 0xcf, 0x48, 0x39, 0xd7, 0x76, 0x2, 0xf, 0xb
cgm_x64_range_end:
// movzbq (%rax), %rax; testq %rax, %rax; setne %al
cgm_x64_load_bool: .byte 0x48, 0xf, 0xb6, 0x0, 0x48, 0x85, 0xc0, 0xf, 0x95, 0xc0
cgm_x64_load_bool_end:
// testq %rcx, %rcx; setne %cl; movb %cl, (%rax)
cgm_x64_store_bool: .byte 0x48, 0x85, 0xc9, 0xf, 0x95, 0xc1, 0x88, 0x8
cgm_x64_store_bool_end:
.section __TEXT,__text,regular,pure_instructions
cg_x64_zero_locals:
    stp x29, x30, [sp, #-16]!
    adrp x0, cg_local_bytes@PAGE
    ldr x1, [x0, cg_local_bytes@PAGEOFF]
    cbz x1, cgm_x64_zero_done
    lsr x1, x1, #3
    mov x0, #0
    mov x2, #1
    bl cg_x64_value
    adrp x0, cg_spill_bytes@PAGE
    ldr x9, [x0, cg_spill_bytes@PAGEOFF]
    mov x10, #56
    cg_code 0x8d48, 2            // LEA RDI,[RSP+spill]
    bl cg_x64_stack_operand
    cg_template cgm_x64_zero, cgm_x64_zero_end
cgm_x64_zero_done:
    ldp x29, x30, [sp], #16
    ret

cg_x64_memory:
    cmp x2, #3
    b.eq cgm_x64_done_leaf
    stp x29, x30, [sp, #-16]!
    mov x17, x2
    ldr x14, [x19, #24]
    mov x0, x14
    bl ir_type_width
    mov x16, x0
    cmp x17, #7
    b.hs cgm_x64_indirect
    ldr x0, [x19, #16]
    cmp x17, #5
    b.ne cgm_x64_object
    ldr x0, [x19, #8]
cgm_x64_object:
    adrp x15, ir_locals@PAGE
    add x15, x15, ir_locals@PAGEOFF
    add x15, x15, x0, lsl #6
    ldp x0, x1, [x19, #32]
    mov x2, #1
    bl cg_x64_value
    ldr x1, [x15, #24]
    mov x0, #0
    mov x2, #2
    bl cg_x64_value
    cg_template cgm_x64_bound, cgm_x64_bound_end
    bl cgm_x64_scale
    adrp x0, cg_spill_bytes@PAGE
    ldr x9, [x0, cg_spill_bytes@PAGEOFF]
    ldr x0, [x15, #32]
    add x9, x9, x0
    mov x10, #0
    cg_code 0x8d48, 2            // LEA RAX,[RSP+object]
    bl cg_x64_stack_operand
    cg_code 0xc80148, 3          // ADD RAX,RCX
    b cgm_x64_access
cgm_x64_indirect:
    adrp x0, ir_memory_bytes@PAGE
    ldr x15, [x0, ir_memory_bytes@PAGEOFF]
    cmp x15, x16
    b.hs Lcgm_x64_arena_fits
    cg_code 0x0b0f, 2
    b cgm_x64_done
Lcgm_x64_arena_fits:
    ldp x0, x1, [x19, #32]
    mov x2, #0
    bl cg_x64_value
    ldp x0, x1, [x19, #48]
    mov x2, #1
    bl cg_x64_value
    adrp x0, ir_memory_bytes@PAGE
    ldr x15, [x0, ir_memory_bytes@PAGEOFF]
    bl cg_memory_index_limit
    mov x0, #0
    mov x2, #2
    bl cg_x64_value
    cg_template cgm_x64_bound, cgm_x64_bound_end
    bl cgm_x64_scale
    cg_template cgm_x64_add_checked, cgm_x64_add_checked_end
    adrp x0, cg_spill_bytes@PAGE
    ldr x9, [x0, cg_spill_bytes@PAGEOFF]
    mov x10, #8
    cg_code 0x8d48, 2            // LEA RCX,[RSP+spill]
    bl cg_x64_stack_operand
    subs x1, x15, x16
    csel x1, x1, xzr, hs
    mov x0, #0
    mov x2, #2
    bl cg_x64_value
    cg_template cgm_x64_range, cgm_x64_range_end
cgm_x64_access:
    cmp x17, #6
    b.eq cgm_x64_save
    cmp x17, #5
    b.eq cgm_x64_store_value
    cmp x17, #8
    b.eq cgm_x64_store_pointer_value
    cbz x14, cgm_x64_bool_load
    cmp x14, #1
    b.eq cgm_x64_byte_load
    cmp x14, #2
    b.eq cgm_x64_short_load
    cmp x14, #3
    b.eq cgm_x64_int_load
    cmp x14, #4
    b.eq cgm_x64_long_load
    cg_code 0x00b70f48, 4        // MOVZX RAX,word [RAX]
    b cgm_x64_save
cgm_x64_byte_load:
    cg_code 0x00be0f48, 4
    b cgm_x64_save
cgm_x64_short_load:
    cg_code 0x00bf0f48, 4
    b cgm_x64_save
cgm_x64_int_load:
    cg_code 0x006348, 3
    b cgm_x64_save
cgm_x64_long_load:
    cg_code 0x008b48, 3
    b cgm_x64_save
cgm_x64_bool_load:
    cg_template cgm_x64_load_bool, cgm_x64_load_bool_end
cgm_x64_save:
    bl cg_x64_save
    b cgm_x64_done
cgm_x64_store_value:
    ldp x0, x1, [x19, #48]
    b cgm_x64_store_emit
cgm_x64_store_pointer_value:
    ldp x0, x1, [x19, #8]
cgm_x64_store_emit:
    mov x2, #1
    bl cg_x64_value
    cbz x14, cgm_x64_bool_store
    cmp x16, #1
    b.eq cgm_x64_byte_store
    cmp x16, #2
    b.eq cgm_x64_short_store
    cmp x16, #4
    b.eq cgm_x64_int_store
    cg_code 0x088948, 3
    b cgm_x64_done
cgm_x64_byte_store:
    cg_code 0x0888, 2
    b cgm_x64_done
cgm_x64_short_store:
    cg_code 0x088966, 3
    b cgm_x64_done
cgm_x64_int_store:
    cg_code 0x0889, 2
    b cgm_x64_done
cgm_x64_bool_store:
    cg_template cgm_x64_store_bool, cgm_x64_store_bool_end
cgm_x64_done:
    ldp x29, x30, [sp], #16
cgm_x64_done_leaf:
    ret
cgm_x64_scale:
    stp x29, x30, [sp, #-16]!
    cmp x16, #2
    b.eq cgm_x64_scale_one
    cg_code 0xe1c148, 3
    clz x0, x16
    mov x1, #63
    sub x0, x1, x0
    bl e_byte
    b cgm_x64_scale_done
cgm_x64_scale_one:
    cg_code 0xe1d148, 3
cgm_x64_scale_done:
    ldp x29, x30, [sp], #16
    ret
