// IR v2: bounded, zero-initialized local storage. See AMEND-005.
.equ IR_MAX_LOCALS, 256
.equ IR_MAX_MEMORY, 65536
.section __DATA,__bss
.align 3
ir_extended: .zero 8
ir_local_count: .zero 8
ir_memory_bytes: .zero 8
ir_locals: .zero IR_MAX_LOCALS * 64
.section __TEXT,__const
ir_header_v2: .asciz "irprogram v=2\nfunction _start ret=03 next="
ir_locals_text: .asciz " locals="
ir_memory_text: .asciz " memory="
ir_local_text: .asciz "local id="
ir_count_text: .asciz " count="
ir_offset_text: .asciz " offset="
ir_load_text: .asciz "load dest="
ir_store_text: .asciz "store object="
ir_address_text: .asciz "address dest="
ir_pload_text: .asciz "pload dest="
ir_pstore_text: .asciz "pstore value="
ir_object_text: .asciz " object="
ir_index_text: .asciz " index="
ir_value_text: .asciz " value="
ir_pointer_text: .asciz " pointer="
ir_type_names: .asciz "boolean", "byte", "short", "integer", "long", "char"
ir_type_ids: .byte 0, 1, 2, 3, 4, 7
Lir_memory_error: .ascii "error: invalid local memory construct (name, type, scope, size, index or operands)\n"
Lir_memory_error_end:
.section __TEXT,__text,regular,pure_instructions
ir_memory_error:
    adrp x1, Lir_memory_error@PAGE
    add x1, x1, Lir_memory_error@PAGEOFF
    mov x2, #(Lir_memory_error_end-Lir_memory_error)
    b mlx_fatal

// Allocate one zero-initialized record; x20 is scratch across lowering helpers.
ir_new_record:
    cmp x22, #IR_MAX_INSTRUCTIONS
    b.hs ir_capacity_error
    add x20, x28, x22, lsl #6
    add x22, x22, #1
    ret

// x0=type -> x0=width. Scratch x8.
ir_type_width:
    cmp x0, #7
    b.eq ir_width_char
    cmp x0, #4
    b.hi ir_memory_error
    cbz x0, ir_width_bool
    sub x0, x0, #1
    mov x8, #1
    lsl x0, x8, x0
    ret
ir_width_char:
    mov x0, #2
    ret
ir_width_bool:
    mov x0, #1
    ret

// x0=name pointer, x1=length -> x0=id or -1, x1=entry. Scratch x2..x8.
ir_find_name:
    mov x2, x0
    mov x3, x1
    adrp x4, ir_local_count@PAGE
    ldr x4, [x4, ir_local_count@PAGEOFF]
    adrp x1, ir_locals@PAGE
    add x1, x1, ir_locals@PAGEOFF
    mov x0, #0
    adrp x5, flow_mode@PAGE
    ldr x5, [x5, flow_mode@PAGEOFF]
    cbz x5, ir_find_next
    adrp x5, flow_local_start@PAGE
    ldr x0, [x5, flow_local_start@PAGEOFF]
    add x1, x1, x0, lsl #6
ir_find_next:
    cmp x0, x4
    b.hs ir_find_missing
    ldr x5, [x1, #8]
    cmp x3, x5
    b.ne ir_find_advance
    ldr x5, [x1]
    mov x6, #0
ir_find_byte:
    cmp x6, x3
    b.hs ir_find_done
    ldrb w7, [x2, x6]
    ldrb w8, [x5, x6]
    cmp w7, w8
    b.ne ir_find_advance
    add x6, x6, #1
    b ir_find_byte
ir_find_advance:
    add x0, x0, #1
    add x1, x1, #64
    b ir_find_next
ir_find_missing:
    mov x0, #-1
ir_find_done:
    ret

// x0=VAR -> object ID and entry. Only local/default references are accepted.
ir_symbol:
    ldr w2, [x0]
    cmp w2, #O_VAR
    b.ne ir_memory_error
    ldr w2, [x0, #4]
    cmp w2, #1
    b.eq ir_symbol_scope_ok
    cmp w2, #3
    b.ne ir_memory_error
ir_symbol_scope_ok:
    stp x29, x30, [sp, #-16]!
    ldp x0, x1, [x0, #OP_A]
    bl ir_find_name
    cmn x0, #1
    b.eq ir_memory_error
    ldp x29, x30, [sp], #16
    ret
ir_scalar_symbol:
    stp x29, x30, [sp, #-16]!
    bl ir_symbol
    ldr x2, [x1, #24]
    cmp x2, #1
    b.ne ir_memory_error
    ldp x29, x30, [sp], #16
    ret
ir_variable_value:
    stp x29, x30, [sp, #-16]!
    bl ir_scalar_symbol
    bl ir_new_record
    mov x2, #4
    str x2, [x20]
    str x23, [x20, #8]
    str x0, [x20, #16]
    ldr x2, [x1, #16]
    str x2, [x20, #24]
    mov x0, #1
    mov x1, x23
    add x23, x23, #1
    ldp x29, x30, [sp], #16
    ret

ir_lower_local:
    adrp x0, ir_extended@PAGE
    mov x1, #1
    str x1, [x0, ir_extended@PAGEOFF]
    ldr x0, [x19, #ST_A]
    cmp x0, #1
    b.eq ir_local_scope_ok
    cmp x0, #3
    b.ne ir_memory_error
ir_local_scope_ok:
    ldp x0, x1, [x19, #ST_F]
    cbz x1, ir_memory_error
    bl ir_find_name
    cmn x0, #1
    b.ne ir_memory_error
    adrp x9, ir_local_count@PAGE
    ldr x10, [x9, ir_local_count@PAGEOFF]
    cmp x10, #IR_MAX_LOCALS
    b.hs ir_memory_error
    // find_name leaves x1 at the next free entry.
    ldp x2, x3, [x19, #ST_F]
    stp x2, x3, [x1]
    ldr x0, [x19, #ST_B]
    cmp x0, #9
    b.ne ir_local_primitive
    mov x0, #4
    ldr x11, [x19, #ST_C]
    b ir_local_type
ir_local_primitive:
    mov x11, #1
    ldr x2, [x19, #ST_E]
    cbz x2, ir_local_type
    ldr x11, [x19, #ST_D]
ir_local_type:
    str x0, [x1, #16]
    bl ir_type_width
    cmp x11, #1
    b.lt ir_memory_error
    mov x2, #IR_MAX_MEMORY
    udiv x2, x2, x0
    cmp x11, x2
    b.hi ir_memory_error
    str x11, [x1, #24]
    adrp x12, ir_memory_bytes@PAGE
    ldr x2, [x12, ir_memory_bytes@PAGEOFF]
    sub x3, x0, #1
    add x2, x2, x3
    neg x3, x0
    and x2, x2, x3
    str x2, [x1, #32]
    mul x3, x11, x0
    str x3, [x1, #40]
    add x2, x2, x3
    cmp x2, #IR_MAX_MEMORY
    b.hi ir_memory_error
    str x2, [x12, ir_memory_bytes@PAGEOFF]
    add x2, x10, #1
    str x2, [x9, ir_local_count@PAGEOFF]
    bl ir_new_record
    mov x2, #3
    str x2, [x20]
    str x10, [x20, #8]
    b ir_advance

// Canonical type marker, compared as syntax rather than a symbol-table lookup.
ir_memory_type:
    cbz x0, ir_memory_error
    ldr w2, [x0]
    cmp w2, #O_VAR
    b.ne ir_memory_error
    ldp x2, x3, [x0, #OP_A]
    adrp x4, ir_type_names@PAGE
    add x4, x4, ir_type_names@PAGEOFF
    mov x5, #0
ir_type_try:
    mov x6, #0
ir_type_byte:
    ldrb w7, [x4, x6]
    cbz w7, ir_type_end
    cmp x6, x3
    b.hs ir_type_skip
    ldrb w8, [x2, x6]
    cmp w7, w8
    b.ne ir_type_skip
    add x6, x6, #1
    b ir_type_byte
ir_type_end:
    cmp x6, x3
    b.eq ir_type_found
ir_type_skip:
    ldrb w7, [x4], #1
    cbnz w7, ir_type_skip
    add x5, x5, #1
    cmp x5, #6
    b.lo ir_type_try
    b ir_memory_error
ir_type_found:
    adrp x4, ir_type_ids@PAGE
    add x4, x4, ir_type_ids@PAGEOFF
    ldrb w0, [x4, x5]
    ret

// Temporary frame: kind/type/object/valueAST/baseAST/indexAST at 0..40;
// lowered value/base/index pairs at 48/64/80. The AST and implicit result stay
// unchanged until all operands are captured and the final record is appended.
ir_lower_memory:
    adrp x0, ir_extended@PAGE
    mov x1, #1
    str x1, [x0, ir_extended@PAGEOFF]
    sub sp, sp, #96
    stp xzr, xzr, [sp, #16]
    stp xzr, xzr, [sp, #32]
    stp xzr, xzr, [sp, #48]
    stp xzr, xzr, [sp, #64]
    stp xzr, xzr, [sp, #80]
    ldr x0, [x19, #ST_B]
    cbz x0, ir_memory_error
    ldr x2, [x19, #ST_A]
    cmp x2, #11
    b.eq ir_parse_store
    cmp x2, #33
    b.eq ir_parse_address
    mov x3, #4
    str x3, [sp]
    ldr w2, [x0]
    cmp w2, #O_ADDR
    b.ne ir_parse_load_plain
    ldr x2, [x0, #OP_A]
    cmp x2, #1
    b.ne ir_memory_error
    ldr x1, [x0, #OP_NEXT]
    ldr x0, [x0, #OP_B]
    b ir_parse_named
ir_parse_load_plain:
    ldr x1, [x0, #OP_NEXT]
    cbz x1, ir_parse_named
    ldr w2, [x1]
    cmp w2, #O_ADDR
    b.ne ir_parse_named
    ldr x2, [x1, #OP_A]
    cmp x2, #3
    b.ne ir_parse_named
    mov x3, #7
    str x3, [sp]
    b ir_parse_pointer
ir_parse_address:
    mov x3, #6
    str x3, [sp]
    ldr x1, [x0, #OP_NEXT]
    b ir_parse_named
ir_parse_store:
    mov x3, #5
    str x3, [sp]
    str x0, [sp, #24]
    ldr x1, [x0, #OP_NEXT]
    cbz x1, ir_memory_error
    ldr w2, [x1]
    cmp w2, #O_ADDR
    b.eq ir_parse_store_named
    // TYPE VALUE through POINTER
    str x1, [sp, #24]
    ldr x1, [x1, #OP_NEXT]
    cbz x1, ir_memory_error
    mov x3, #8
    str x3, [sp]
    b ir_parse_pointer
ir_parse_store_named:
    ldr x2, [x1, #OP_A]
    cbnz x2, ir_memory_error
    ldr x0, [x1, #OP_B]
    ldr x1, [x1, #OP_NEXT]
ir_parse_named:
    str x1, [sp, #40]
    bl ir_symbol
    str x0, [sp, #16]
    ldr x0, [x1, #16]
    str x0, [sp, #8]
    b ir_parse_index
ir_parse_pointer:
    ldr w2, [x1]
    cmp w2, #O_ADDR
    b.ne ir_memory_error
    ldr x2, [x1, #OP_A]
    cmp x2, #3
    b.ne ir_memory_error
    ldr x2, [x1, #OP_B]
    str x2, [sp, #32]
    ldr x1, [x1, #OP_NEXT]
    str x1, [sp, #40]
    bl ir_memory_type
    str x0, [sp, #8]
ir_parse_index:
    ldr x0, [sp, #40]
    cbz x0, ir_memory_values
    ldr w2, [x0]
    cmp w2, #O_ADDR
    b.ne ir_memory_error
    ldr x2, [x0, #OP_A]
    cmp x2, #2
    b.ne ir_memory_error
    ldr x2, [x0, #OP_NEXT]
    cbnz x2, ir_memory_error
    ldr x0, [x0, #OP_B]
    str x0, [sp, #40]
ir_memory_values:
    ldr x0, [sp, #24]
    mov x1, x24
    bl ir_lower_value
    stp x0, x1, [sp, #48]
    ldr x0, [sp, #32]
    mov x1, x24
    bl ir_lower_value
    stp x0, x1, [sp, #64]
    ldr x0, [sp, #40]
    mov x1, x24
    bl ir_lower_value
    stp x0, x1, [sp, #80]
    ldr x2, [sp]
    cmp x2, #7
    b.hs ir_memory_record
    cbnz x0, ir_memory_record
    ldr x2, [sp, #16]
    adrp x3, ir_locals@PAGE
    add x3, x3, ir_locals@PAGEOFF
    add x3, x3, x2, lsl #6
    ldr x3, [x3, #24]
    cmp x1, x3
    b.hs ir_memory_error
ir_memory_record:
    bl ir_new_record
    ldp x2, x3, [sp]
    str x2, [x20]
    str x3, [x20, #24]
    cmp x2, #7
    b.hs ir_memory_pointer_record
    ldr x3, [sp, #16]
    ldp x0, x1, [sp, #80]
    stp x0, x1, [x20, #32]
    cmp x2, #5
    b.eq ir_memory_store_record
    str x3, [x20, #16]
    b ir_memory_result
ir_memory_store_record:
    str x3, [x20, #8]
    ldp x0, x1, [sp, #48]
    stp x0, x1, [x20, #48]
    b ir_memory_done
ir_memory_pointer_record:
    ldp x0, x1, [sp, #64]
    stp x0, x1, [x20, #32]
    ldp x0, x1, [sp, #80]
    stp x0, x1, [x20, #48]
    cmp x2, #8
    b.ne ir_memory_result
    ldp x0, x1, [sp, #48]
    stp x0, x1, [x20, #8]
    b ir_memory_done
ir_memory_result:
    str x23, [x20, #8]
    mov x24, x23
    add x23, x23, #1
ir_memory_done:
    add sp, sp, #96
    b ir_advance

ir_dump_memory:
    cmp x2, #3
    b.eq ir_dump_local
    cmp x2, #5
    b.eq ir_dump_store
    cmp x2, #8
    b.eq ir_dump_pstore
    cmp x2, #6
    b.eq ir_dump_address
    cmp x2, #7
    b.eq ir_dump_pload
    ir_text ir_load_text
    b ir_dump_memory_dest
ir_dump_address:
    ir_text ir_address_text
    b ir_dump_memory_dest
ir_dump_pload:
    ir_text ir_pload_text
ir_dump_memory_dest:
    ldr x0, [x20, #8]
    bl e_i64
    ldr x2, [x20]
    cmp x2, #7
    b.eq ir_dump_pointer
    ir_text ir_object_text
    ldr x0, [x20, #16]
    bl e_i64
    b ir_dump_named_tail
ir_dump_store:
    ir_text ir_store_text
    ldr x0, [x20, #8]
    bl e_i64
ir_dump_named_tail:
    bl ir_dump_memory_type
    ir_text ir_index_text
    ldp x0, x1, [x20, #32]
    bl ir_emit_value
    ldr x2, [x20]
    cmp x2, #5
    b.ne ir_dump_newline
    ir_text ir_value_text
    ldp x0, x1, [x20, #48]
    bl ir_emit_value
    b ir_dump_newline
ir_dump_pstore:
    ir_text ir_pstore_text
    ldp x0, x1, [x20, #8]
    bl ir_emit_value
ir_dump_pointer:
    bl ir_dump_memory_type
    ir_text ir_pointer_text
    ldp x0, x1, [x20, #32]
    bl ir_emit_value
    ir_text ir_index_text
    ldp x0, x1, [x20, #48]
    bl ir_emit_value
    b ir_dump_newline
ir_dump_local:
    ir_text ir_local_text
    ldr x0, [x20, #8]
    bl e_i64
    ir_text ir_ty
    bl ir_dump_local_entry
    ldr w0, [x0, #16]
    bl e_hex2
    ir_text ir_count_text
    bl ir_dump_local_entry
    ldr x0, [x0, #24]
    bl e_i64
    ir_text ir_offset_text
    bl ir_dump_local_entry
    ldr x0, [x0, #32]
    bl e_i64
    b ir_dump_newline
ir_dump_local_entry:
    adrp x0, ir_locals@PAGE
    add x0, x0, ir_locals@PAGEOFF
    ldr x1, [x20, #8]
    add x0, x0, x1, lsl #6
    ret
ir_dump_memory_type:
    stp x29, x30, [sp, #-16]!
    ir_text ir_ty
    ldr w0, [x20, #24]
    bl e_hex2
    ldp x29, x30, [sp], #16
    ret
