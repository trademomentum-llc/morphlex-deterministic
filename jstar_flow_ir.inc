// AMEND-006: structured IR, function signatures, local scopes and call arguments.
.equ FLOW_MAX_FUNCTIONS, 64
.equ FLOW_MAX_DEPTH, 64
.equ FF_NAME, 0
.equ FF_LEN, 8
.equ FF_BODY, 16
.equ FF_PARAMS, 24
.equ FF_ARGC, 32
.equ FF_FIRST, 40
.equ FF_COUNT, 48
.equ FF_VREGS, 56
.equ FF_LOCAL_FIRST, 64
.equ FF_LOCALS, 72
.equ FF_MEMORY, 80
.equ FF_CODE, 88
.section __DATA,__bss
.align 4
flow_mode: .zero 8
flow_count: .zero 8
flow_current: .zero 8
flow_local_start: .zero 8
flow_depth: .zero 8
flow_phase: .zero 8
flow_param: .zero 8
flow_param_index: .zero 8
flow_call_count: .zero 8
flow_functions: .zero FLOW_MAX_FUNCTIONS * 128
flow_regions: .zero FLOW_MAX_DEPTH * 128
flow_call_args: .zero IR_MAX_INSTRUCTIONS * 96
flow_param_decl: .zero 80
.section __TEXT,__const
flow_entry_name: .ascii "_start"
flow_error_text: .ascii "error: invalid control flow or function (shape, name, arity or limit)\n"
flow_error_end:
flow_header: .asciz "irprogram v=3\n"
flow_function_text: .asciz "function id="
flow_name_text: .asciz " name="
flow_args_text: .asciz " args="
flow_next_text: .asciz " next="
flow_record_text: .asciz "n="
flow_compare_text: .asciz "cmp dest="
flow_branch_text: .asciz "branchz cond="
flow_jump_text: .asciz "jump target="
flow_target_text: .asciz " target="
flow_call_text: .asciz "call dest="
flow_callee_text: .asciz " function="
flow_argc_text: .asciz " argc="
flow_acc_text: .asciz "acc value="
.section __TEXT,__text,regular,pure_instructions
flow_error:
    adrp x1, flow_error_text@PAGE
    add x1, x1, flow_error_text@PAGEOFF
    adrp x2, flow_error_end@PAGE
    add x2, x2, flow_error_end@PAGEOFF
    sub x2, x2, x1
    b mlx_fatal

// Current function metadata. Scratch x0,x1 only.
flow_function:
    adrp x0, flow_functions@PAGE
    add x0, x0, flow_functions@PAGEOFF
    adrp x1, flow_current@PAGE
    ldr x1, [x1, flow_current@PAGEOFF]
    add x0, x0, x1, lsl #7
    ret

// Name lookup: x0=bytes,x1=len -> x0=function ID or -1. Scratch x1..x8.
flow_find:
    mov x2, x0
    mov x3, x1
    adrp x4, flow_count@PAGE
    ldr x4, [x4, flow_count@PAGEOFF]
    adrp x1, flow_functions@PAGE
    add x1, x1, flow_functions@PAGEOFF
    mov x0, #0
Lflow_find_next:
    cmp x0, x4
    b.hs Lflow_find_missing
    ldr x5, [x1, #FF_LEN]
    cmp x5, x3
    b.ne Lflow_find_advance
    ldr x5, [x1, #FF_NAME]
    mov x6, #0
Lflow_find_byte:
    cmp x6, x3
    b.hs Lflow_find_done
    ldrb w7, [x2, x6]
    ldrb w8, [x5, x6]
    cmp w7, w8
    b.ne Lflow_find_advance
    add x6, x6, #1
    b Lflow_find_byte
Lflow_find_advance:
    add x0, x0, #1
    add x1, x1, #128
    b Lflow_find_next
Lflow_find_missing:
    mov x0, #-1
Lflow_find_done:
    ret

// Collect top-level signatures and decide whether structured execution is needed.
flow_prepare:
    stp x29, x30, [sp, #-16]!
    stp x19, x20, [sp, #-16]!
    mov x19, x0
    adrp x20, flow_functions@PAGE
    add x20, x20, flow_functions@PAGEOFF
    adrp x1, flow_entry_name@PAGE
    add x1, x1, flow_entry_name@PAGEOFF
    str x1, [x20, #FF_NAME]
    mov x1, #6
    str x1, [x20, #FF_LEN]
    str x0, [x20, #FF_BODY]
    adrp x0, flow_count@PAGE
    mov x1, #1
    str x1, [x0, flow_count@PAGEOFF]
Lflow_prepare_next:
    cbz x19, Lflow_prepare_done
    ldr x0, [x19]
    cmp x0, #S_FUNC
    b.eq Lflow_prepare_function
    cmp x0, #S_CF
    b.eq Lflow_prepare_enable
    cmp x0, #S_RET
    b.ne Lflow_prepare_op
    ldr x0, [x19, #ST_NEXT]
    cbnz x0, Lflow_prepare_enable
    b Lflow_prepare_advance
Lflow_prepare_op:
    cmp x0, #S_EXEC
    b.ne Lflow_prepare_advance
    ldr x0, [x19, #ST_A]
    cmp x0, #18
    b.eq Lflow_prepare_enable
    cmp x0, #6
    b.lo Lflow_prepare_advance
    cmp x0, #9
    b.hi Lflow_prepare_advance
    b Lflow_prepare_enable
Lflow_prepare_function:
    ldp x0, x1, [x19, #ST_A]
    cbz x1, flow_error
    bl flow_find
    cmn x0, #1
    b.ne flow_error
    adrp x2, flow_count@PAGE
    ldr x3, [x2, flow_count@PAGEOFF]
    cmp x3, #FLOW_MAX_FUNCTIONS
    b.hs flow_error
    adrp x20, flow_functions@PAGE
    add x20, x20, flow_functions@PAGEOFF
    add x20, x20, x3, lsl #7
    ldp x0, x1, [x19, #ST_A]
    stp x0, x1, [x20, #FF_NAME]
    ldr x0, [x19, #ST_E]
    str x0, [x20, #FF_BODY]
    ldr x0, [x19, #ST_C]
    str x0, [x20, #FF_PARAMS]
    ldr x0, [x19, #ST_D]
    cmp x0, #6
    b.hi flow_error
    str x0, [x20, #FF_ARGC]
    add x3, x3, #1
    str x3, [x2, flow_count@PAGEOFF]
Lflow_prepare_enable:
    adrp x0, flow_mode@PAGE
    mov x1, #1
    str x1, [x0, flow_mode@PAGEOFF]
Lflow_prepare_advance:
    ldr x19, [x19, #ST_NEXT]
    b Lflow_prepare_next
Lflow_prepare_done:
    adrp x0, flow_mode@PAGE
    ldr x0, [x0, flow_mode@PAGEOFF]
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

flow_begin:
    bl flow_function
    str x22, [x0, #FF_FIRST]
    ldr x23, [x0, #FF_ARGC]
    adrp x1, ir_local_count@PAGE
    ldr x1, [x1, ir_local_count@PAGEOFF]
    str x1, [x0, #FF_LOCAL_FIRST]
    adrp x2, flow_local_start@PAGE
    str x1, [x2, flow_local_start@PAGEOFF]
    adrp x1, ir_memory_bytes@PAGE
    str xzr, [x1, ir_memory_bytes@PAGEOFF]
    adrp x1, flow_param_index@PAGE
    str xzr, [x1, flow_param_index@PAGEOFF]
    ldr x0, [x0, #FF_PARAMS]
    adrp x1, flow_param@PAGE
    str x0, [x1, flow_param@PAGEOFF]
    adrp x1, flow_phase@PAGE
    mov x2, #1
    str x2, [x1, flow_phase@PAGEOFF]
flow_next_parameter:
    adrp x0, flow_param@PAGE
    ldr x0, [x0, flow_param@PAGEOFF]
    cbz x0, flow_body_begin
    // Reuse ordinary declaration validation/layout with a synthetic AST node.
    adrp x19, flow_param_decl@PAGE
    add x19, x19, flow_param_decl@PAGEOFF
    mov x1, #1
    str x1, [x19, #ST_A]
    ldr x1, [x0, #PR_TY]
    str x1, [x19, #ST_B]
    ldp x1, x2, [x0, #PR_NAME]
    stp x1, x2, [x19, #ST_F]
    b ir_lower_local
flow_parameter_done:
    bl ir_new_record
    mov x2, #5
    str x2, [x20]
    adrp x2, ir_local_count@PAGE
    ldr x2, [x2, ir_local_count@PAGEOFF]
    sub x2, x2, #1
    str x2, [x20, #8]
    adrp x2, flow_param@PAGE
    ldr x3, [x2, flow_param@PAGEOFF]
    ldr x4, [x3, #PR_TY]
    str x4, [x20, #24]
    ldr x3, [x3, #PR_NEXT]
    str x3, [x2, flow_param@PAGEOFF]
    adrp x2, flow_param_index@PAGE
    ldr x3, [x2, flow_param_index@PAGEOFF]
    mov x4, #1
    stp x4, x3, [x20, #48]
    add x3, x3, #1
    str x3, [x2, flow_param_index@PAGEOFF]
    b flow_next_parameter
flow_body_begin:
    adrp x0, flow_phase@PAGE
    str xzr, [x0, flow_phase@PAGEOFF]
    bl flow_function
    ldr x19, [x0, #FF_BODY]
    b ir_lower_next
flow_definition:
    adrp x0, flow_current@PAGE
    ldr x0, [x0, flow_current@PAGEOFF]
    cbnz x0, flow_error
    adrp x0, flow_depth@PAGE
    ldr x0, [x0, flow_depth@PAGEOFF]
    cbnz x0, flow_error
    b flow_advance

flow_argument_value:
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbz x2, flow_error
    ldr x2, [x0, #OP_A]
    stp x29, x30, [sp, #-16]!
    str x2, [sp]
    bl flow_function
    ldr x0, [x0, #FF_ARGC]
    ldr x1, [sp]
    cmp x1, x0
    b.hs flow_error
    mov x0, #1
    ldr x30, [sp, #8]
    add sp, sp, #16
    ret
flow_accumulator_value:
    mov x0, #2
    mov x1, #0
    ret
flow_advance:
    adrp x0, flow_phase@PAGE
    ldr x0, [x0, flow_phase@PAGEOFF]
    cbnz x0, flow_parameter_done
    cmn x24, #1
    b.eq Lflow_advance_source
    bl ir_new_record
    mov x2, #15
    str x2, [x20]
    mov x0, #1
    stp x0, x24, [x20, #32]
Lflow_advance_source:
    ldr x19, [x19, #ST_NEXT]
    b ir_lower_next
flow_lower_return:
    ldr x0, [x19, #ST_A]
    bl ir_lower_value
    bl ir_new_record
    mov x2, #12
    str x2, [x20]
    stp x0, x1, [x20, #32]
    b flow_advance

flow_lower_compare:
    sub sp, sp, #32
    ldr x0, [x19, #ST_B]
    cbz x0, flow_error
    ldr x1, [x0, #OP_NEXT]
    cbz x1, flow_error
    ldr x2, [x1, #OP_NEXT]
    cbnz x2, flow_error
    bl ir_validate_operands
    ldr x0, [x19, #ST_B]
    bl ir_lower_value
    stp x0, x1, [sp]
    ldr x0, [x19, #ST_B]
    ldr x0, [x0, #OP_NEXT]
    bl ir_lower_value
    stp x0, x1, [sp, #16]
    bl ir_new_record
    mov x2, #9
    str x2, [x20]
    str x23, [x20, #8]
    ldr x2, [x19, #ST_A]
    sub x2, x2, #6
    str x2, [x20, #16]
    ldp x0, x1, [sp]
    stp x0, x1, [x20, #32]
    ldp x0, x1, [sp, #16]
    stp x0, x1, [x20, #48]
    add sp, sp, #32
    mov x24, x23
    add x23, x23, #1
    b flow_advance

flow_lower_call:
    sub sp, sp, #128            // fn/count/cursor then six value pairs
    ldr x0, [x19, #ST_B]
    cbz x0, flow_error
    ldr w2, [x0]
    cmp w2, #O_VAR
    b.ne flow_error
    ldr x2, [x0, #OP_NEXT]
    str x2, [sp, #16]
    ldp x0, x1, [x0, #OP_A]
    bl flow_find
    cmn x0, #1
    b.eq flow_error
    cbz x0, flow_error          // _start is an entry, not callable
    str x0, [sp]
    str xzr, [sp, #8]
Lflow_call_arg:
    ldr x0, [sp, #16]
    cbz x0, Lflow_call_ready
    ldr x2, [sp, #8]
    cmp x2, #6
    b.hs flow_error
    ldr x2, [x0, #OP_NEXT]
    str x2, [sp, #16]
    bl ir_lower_value
    ldr x2, [sp, #8]
    add x3, sp, #32
    add x3, x3, x2, lsl #4
    stp x0, x1, [x3]
    add x2, x2, #1
    str x2, [sp, #8]
    b Lflow_call_arg
Lflow_call_ready:
    ldr x2, [sp]
    adrp x3, flow_functions@PAGE
    add x3, x3, flow_functions@PAGEOFF
    add x3, x3, x2, lsl #7
    ldr x3, [x3, #FF_ARGC]
    ldr x4, [sp, #8]
    cmp x3, x4
    b.ne flow_error
    bl ir_new_record
    mov x3, #13
    str x3, [x20]
    str x23, [x20, #8]
    str x2, [x20, #16]
    str x4, [x20, #24]
    adrp x3, flow_call_count@PAGE
    ldr x5, [x3, flow_call_count@PAGEOFF]
    cmp x5, #IR_MAX_INSTRUCTIONS
    b.hs ir_capacity_error
    str x5, [x20, #32]
    add x6, x5, #1
    str x6, [x3, flow_call_count@PAGEOFF]
    mov x6, #96
    mul x5, x5, x6
    adrp x3, flow_call_args@PAGE
    add x3, x3, flow_call_args@PAGEOFF
    add x3, x3, x5
    add x5, sp, #32
Lflow_call_copy:
    cbz x4, Lflow_call_done
    ldp x0, x1, [x5], #16
    stp x0, x1, [x3], #16
    sub x4, x4, #1
    b Lflow_call_copy
Lflow_call_done:
    add sp, sp, #128
    mov x24, x23
    add x23, x23, #1
    b flow_advance

// Region frames: continuation +0, AST +8, phase +16, zero-branch +24,
// end-jump +32, loop record +40. Max64 prevents unbounded compiler recursion.
flow_region:
    adrp x0, flow_depth@PAGE
    ldr x1, [x0, flow_depth@PAGEOFF]
    sub x1, x1, #1
    adrp x0, flow_regions@PAGE
    add x0, x0, flow_regions@PAGEOFF
    add x0, x0, x1, lsl #7
    ret
flow_lower_region:
    ldr x2, [x19, #ST_A]
    cbz x2, Lflow_region_shape_ok
    cmp x2, #2
    b.eq Lflow_region_condition
    cmp x2, #3
    b.ne flow_error
    ldr x0, [x19, #ST_D]
    cbnz x0, flow_error         // while-else is not part of this profile
Lflow_region_condition:
    ldr x0, [x19, #ST_B]
    cbz x0, flow_error
    ldr x1, [x0]
    cmp x1, #S_EXEC
    b.ne flow_error
    ldr x1, [x0, #ST_A]
    cmp x1, #3
    b.ls Lflow_region_shape_ok
    cmp x1, #5
    b.lo flow_error
    cmp x1, #10
    b.ls Lflow_region_shape_ok
    cmp x1, #18
    b.eq Lflow_region_shape_ok
    cmp x1, #33
    b.ne flow_error
Lflow_region_shape_ok:
    adrp x0, flow_depth@PAGE
    ldr x1, [x0, flow_depth@PAGEOFF]
    cmp x1, #FLOW_MAX_DEPTH
    b.hs flow_error
    add x1, x1, #1
    str x1, [x0, flow_depth@PAGEOFF]
    bl flow_region
    ldr x1, [x19, #ST_NEXT]
    stp x1, x19, [x0]
    str xzr, [x0, #16]
    str x22, [x0, #40]
    ldr x2, [x19, #ST_A]
    cbz x2, Lflow_region_sequence
    ldr x19, [x19, #ST_B]
    b ir_lower_next
Lflow_region_sequence:
    ldr x1, [x19, #ST_B]
    cbnz x1, flow_error
    ldr x1, [x19, #ST_D]
    cbnz x1, flow_error
    mov x1, #3
    str x1, [x0, #16]
    ldr x19, [x19, #ST_C]
    b ir_lower_next
flow_list_done:
    adrp x0, flow_depth@PAGE
    ldr x0, [x0, flow_depth@PAGEOFF]
    cbz x0, flow_function_done
    bl flow_region
    ldr x2, [x0, #16]
    cbz x2, Lflow_condition_done
    cmp x2, #1
    b.eq Lflow_body_done
    cmp x2, #2
    b.ne Lflow_region_pop
    ldr x1, [x0, #32]
    str x22, [x1, #8]
    b Lflow_region_pop
Lflow_condition_done:
    bl ir_new_record
    mov x2, #10
    str x2, [x20]
    mov x2, #2
    stp x2, xzr, [x20, #32]
    str x20, [x0, #24]
    mov x2, #1
    str x2, [x0, #16]
    ldr x1, [x0, #8]
    ldr x19, [x1, #ST_C]
    b ir_lower_next
Lflow_body_done:
    bl ir_new_record
    mov x2, #11
    str x2, [x20]
    ldr x1, [x0, #8]
    ldr x2, [x1, #ST_A]
    cmp x2, #3
    b.eq Lflow_loop_done
    str x20, [x0, #32]
    ldr x2, [x0, #24]
    str x22, [x2, #8]
    mov x2, #2
    str x2, [x0, #16]
    ldr x19, [x1, #ST_D]
    b ir_lower_next
Lflow_loop_done:
    ldr x2, [x0, #40]
    str x2, [x20, #8]
    ldr x2, [x0, #24]
    str x22, [x2, #8]
Lflow_region_pop:
    ldr x19, [x0]
    adrp x0, flow_depth@PAGE
    ldr x1, [x0, flow_depth@PAGEOFF]
    sub x1, x1, #1
    str x1, [x0, flow_depth@PAGEOFF]
    b ir_lower_next
flow_function_done:
    cmp x23, #4094
    b.hi ir_capacity_error
    bl ir_new_record
    mov x2, #12
    str x2, [x20]              // implicit fallthrough return zero
    bl flow_function
    ldr x1, [x0, #FF_FIRST]
    sub x1, x22, x1
    str x1, [x0, #FF_COUNT]
    str x23, [x0, #FF_VREGS]
    adrp x1, ir_local_count@PAGE
    ldr x1, [x1, ir_local_count@PAGEOFF]
    ldr x2, [x0, #FF_LOCAL_FIRST]
    sub x1, x1, x2
    str x1, [x0, #FF_LOCALS]
    adrp x1, ir_memory_bytes@PAGE
    ldr x1, [x1, ir_memory_bytes@PAGEOFF]
    str x1, [x0, #FF_MEMORY]
    adrp x0, flow_current@PAGE
    ldr x1, [x0, flow_current@PAGEOFF]
    add x1, x1, #1
    str x1, [x0, flow_current@PAGEOFF]
    adrp x2, flow_count@PAGE
    ldr x2, [x2, flow_count@PAGEOFF]
    cmp x1, x2
    b.lo flow_begin
    b ir_dump

flow_dump_begin:
    adrp x21, out_buf@PAGE
    add x21, x21, out_buf@PAGEOFF
    adrp x0, flow_current@PAGE
    str xzr, [x0, flow_current@PAGEOFF]
    ir_text flow_header
flow_dump_function:
    bl flow_function
    mov x25, x0
    ir_text flow_function_text
    adrp x0, flow_current@PAGE
    ldr x0, [x0, flow_current@PAGEOFF]
    bl e_i64
    ir_text flow_name_text
    ldp x0, x1, [x25, #FF_NAME]
    bl e_bytes
    ir_text flow_args_text
    ldr x0, [x25, #FF_ARGC]
    bl e_i64
    ir_text flow_next_text
    ldr x0, [x25, #FF_VREGS]
    bl e_i64
    ir_text ir_locals_text
    ldr x0, [x25, #FF_LOCALS]
    bl e_i64
    ir_text ir_memory_text
    ldr x0, [x25, #FF_MEMORY]
    bl e_i64
    ir_text ir_block
    ldr x19, [x25, #FF_FIRST]
    ldr x22, [x25, #FF_COUNT]
    add x22, x22, x19
    add x20, x28, x19, lsl #6
    b ir_dump_next
flow_dump_next_function:
    adrp x0, flow_current@PAGE
    ldr x1, [x0, flow_current@PAGEOFF]
    add x1, x1, #1
    str x1, [x0, flow_current@PAGEOFF]
    adrp x2, flow_count@PAGE
    ldr x2, [x2, flow_count@PAGEOFF]
    cmp x1, x2
    b.lo flow_dump_function
    b ir_flush
flow_dump_prefix:
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbz x2, Lflow_prefix_done
    stp x29, x30, [sp, #-16]!
    ir_text flow_record_text
    mov x0, x19
    bl e_i64
    mov w0, #' '
    bl e_byte
    ldp x29, x30, [sp], #16
Lflow_prefix_done:
    ret
flow_dump_record:
    cmp x2, #9
    b.eq Lflow_dump_compare
    cmp x2, #10
    b.eq Lflow_dump_branch
    cmp x2, #11
    b.eq Lflow_dump_jump
    cmp x2, #12
    b.eq Lflow_dump_return
    cmp x2, #13
    b.eq Lflow_dump_call
    ir_text flow_acc_text
    b Lflow_dump_value
Lflow_dump_return:
    ir_text ir_return
Lflow_dump_value:
    ldp x0, x1, [x20, #32]
    bl ir_emit_value
    b ir_dump_newline
Lflow_dump_jump:
    ir_text flow_jump_text
    b Lflow_dump_target
Lflow_dump_branch:
    ir_text flow_branch_text
    ldp x0, x1, [x20, #32]
    bl ir_emit_value
    ir_text flow_target_text
Lflow_dump_target:
    ldr x0, [x20, #8]
    bl e_i64
    b ir_dump_newline
Lflow_dump_compare:
    ir_text flow_compare_text
    ldr x0, [x20, #8]
    bl e_i64
    ir_text ir_op
    ldr w0, [x20, #16]
    bl e_hex2
    ir_text ir_ty
    ldr w0, [x20, #24]
    bl e_hex2
    ir_text ir_lhs
    ldp x0, x1, [x20, #32]
    bl ir_emit_value
    ir_text ir_rhs
    ldp x0, x1, [x20, #48]
    bl ir_emit_value
    b ir_dump_newline
Lflow_dump_call:
    ir_text flow_call_text
    ldr x0, [x20, #8]
    bl e_i64
    ir_text flow_callee_text
    ldr x0, [x20, #16]
    bl e_i64
    ir_text flow_argc_text
    ldr x0, [x20, #24]
    bl e_i64
    ir_text flow_args_text
    mov x26, #0
    ldr x0, [x20, #32]
    mov x1, #96
    mul x0, x0, x1
    adrp x27, flow_call_args@PAGE
    add x27, x27, flow_call_args@PAGEOFF
    add x27, x27, x0
Lflow_dump_argument:
    ldr x0, [x20, #24]
    cmp x26, x0
    b.hs ir_dump_newline
    cbz x26, Lflow_dump_argument_value
    mov w0, #','
    bl e_byte
Lflow_dump_argument_value:
    ldp x0, x1, [x27], #16
    bl ir_emit_value
    add x26, x26, #1
    b Lflow_dump_argument
