// JStar phase 10, first slice: typed AST -> straight-line IR.
// Build from the repository root. The typed frontend and checked I/O are shared.
// See Tech-Spec.md AMEND-001 for the versioned dump and supported subset.
.equ MLX_EMIT_IR, 1
.include "jstar_typed_arm64.s"

.equ IR_MAX_INSTRUCTIONS, 4096
.equ IR_RECORD_SIZE, 64

.section __DATA,__bss
.align 3
ir_records: .zero IR_MAX_INSTRUCTIONS * IR_RECORD_SIZE

.section __TEXT,__const
ir_header: .asciz "irprogram v=1\nfunction _start ret=03 next="
ir_block: .asciz "\nblock entry\n"
ir_bin: .asciz "bin dest="
ir_un: .asciz "un dest="
ir_op: .asciz " op="
ir_ty: .asciz " ty="
ir_lhs: .asciz " lhs="
ir_rhs: .asciz " rhs="
ir_src: .asciz " src="
ir_nop: .asciz "nop\n"
ir_return: .asciz "return "
ir_void: .asciz "return -\n"
ir_halt: .asciz "halt i:0\n"
Lir_unsupported: .ascii "error: unsupported construct in IR v1\n"
Lir_unsupported_end:
Lir_capacity: .ascii "error: IR instruction capacity exceeded\n"
Lir_capacity_end:

.section __TEXT,__text,regular,pure_instructions
.macro ir_text symbol
    adrp x0, \symbol@PAGE
    add x0, x0, \symbol@PAGEOFF
    bl ir_emit_text
.endm

// Input x0 = typed statement list. Never returns; no stdout before validation
// and lowering finish. x22=count, x23=next vreg, x24=last result (-1 if absent).
// x25=terminator (halt/void/value), x26=value kind, x27=value payload.
.align 4
run_ir:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    stp x21, x22, [sp, #-16]!
    stp x23, x24, [sp, #-16]!
    stp x25, x26, [sp, #-16]!
    stp x27, x28, [sp, #-16]!
    mov x19, x0
    mov x22, #0
    mov x23, #0
    mov x24, #-1
    mov x25, #0
    mov x26, #0
    mov x27, #0
    adrp x28, ir_records@PAGE
    add x28, x28, ir_records@PAGEOFF
    mov x0, x19
    bl flow_prepare
    cbnz x0, flow_begin
ir_lower_next:
    cbz x19, ir_list_end
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbz x2, Lir_statement_ready
    mov x24, #-1
Lir_statement_ready:
    ldr x2, [x19]
    cmp x2, #S_CF
    b.eq flow_lower_region
    cmp x2, #S_FUNC
    b.eq flow_definition
    cmp x2, #S_RET
    b.eq ir_lower_return
    cmp x2, #S_NOP
    b.eq ir_lower_nop
    cmp x2, #S_DECL
    b.eq ir_lower_local
    cmp x2, #S_EXEC
    b.ne ir_unsupported_error
    ldr x2, [x19, #ST_A]
    cmp x2, #18
    b.eq flow_lower_call
    cmp x2, #6
    b.lo Lir_not_compare
    cmp x2, #9
    b.ls flow_lower_compare
Lir_not_compare:
    cmp x2, #10
    b.eq ir_lower_memory
    cmp x2, #11
    b.eq ir_lower_memory
    cmp x2, #33
    b.eq ir_lower_memory
    ldr x0, [x19, #ST_B]
    bl ir_validate_operands         // reject unsupported even if beyond arity
    ldr x2, [x19, #ST_A]
    cmp x2, #3                     // Add, Sub, Mul, Div
    b.ls ir_lower_execute
    cmp x2, #5                     // Neg
    b.eq ir_lower_execute
    b ir_unsupported_error
ir_lower_nop:
    cmp x22, #IR_MAX_INSTRUCTIONS
    b.hs ir_capacity_error
    add x20, x28, x22, lsl #6
    mov x2, #2
    str x2, [x20]
    add x22, x22, #1
    b ir_advance
ir_lower_execute:
    // Scalar operands can append load records. Allocate the operation last.
    sub sp, sp, #32
    ldr x0, [x19, #ST_B]
    mov x1, x24
    bl ir_lower_value
    stp x0, x1, [sp]
    ldr x2, [x19, #ST_A]
    cmp x2, #5
    b.eq ir_execute_record
    ldr x0, [x19, #ST_B]
    cbz x0, ir_lower_rhs
    ldr x0, [x0, #OP_NEXT]
ir_lower_rhs:
    mov x1, x24
    bl ir_lower_value
    stp x0, x1, [sp, #16]
ir_execute_record:
    bl ir_new_record
    ldr x2, [x19, #ST_A]
    cmp x2, #5
    cset x3, eq
    str x3, [x20]
    str x23, [x20, #8]
    csel x2, xzr, x2, eq
    str x2, [x20, #16]
    ldr x2, [x19, #ST_C]
    str x2, [x20, #24]
    ldp x0, x1, [sp]
    stp x0, x1, [x20, #32]
    cbnz x3, ir_execute_done
    ldp x0, x1, [sp, #16]
    stp x0, x1, [x20, #48]
ir_execute_done:
    add sp, sp, #32
    mov x24, x23
    add x23, x23, #1
    b ir_advance
ir_lower_return:
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbnz x2, flow_lower_return
    ldr x0, [x19, #ST_A]
    mov x25, #1                    // void return
    cbz x0, ir_advance
    mov x1, x24
    bl ir_lower_value
    mov x25, #2
    mov x26, x0
    mov x27, x1
ir_advance:
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbnz x2, flow_advance
    ldr x19, [x19, #ST_NEXT]
    b ir_lower_next

ir_list_end:
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbnz x2, flow_list_done
    b ir_dump

// Serialize only after successful lowering; e_* uses the existing output guard.
ir_dump:
.ifdef MLX_EMIT_MACHINE_CODE
    b run_codegen
.endif
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbnz x2, flow_dump_begin
    adrp x21, out_buf@PAGE
    add x21, x21, out_buf@PAGEOFF
    adrp x0, ir_extended@PAGE
    ldr x0, [x0, ir_extended@PAGEOFF]
    cbnz x0, ir_dump_v2
    ir_text ir_header
    b ir_dump_header_ready
ir_dump_v2:
    ir_text ir_header_v2
ir_dump_header_ready:
    mov x0, x23
    bl e_i64
    adrp x0, ir_extended@PAGE
    ldr x0, [x0, ir_extended@PAGEOFF]
    cbz x0, ir_dump_block
    ir_text ir_locals_text
    adrp x0, ir_local_count@PAGE
    ldr x0, [x0, ir_local_count@PAGEOFF]
    bl e_i64
    ir_text ir_memory_text
    adrp x0, ir_memory_bytes@PAGE
    ldr x0, [x0, ir_memory_bytes@PAGEOFF]
    bl e_i64
ir_dump_block:
    ir_text ir_block
    mov x19, #0
    mov x20, x28
ir_dump_next:
    cmp x19, x22
    b.hs ir_dump_term
    bl flow_dump_prefix
    ldr x2, [x20]
    cmp x2, #9
    b.hs flow_dump_record
    cmp x2, #3
    b.hs ir_dump_memory
    cmp x2, #2
    b.eq ir_dump_nop
    cbnz x2, ir_dump_un
    ir_text ir_bin
    b ir_dump_dest
ir_dump_un:
    ir_text ir_un
ir_dump_dest:
    ldr x0, [x20, #8]
    bl e_i64
    ir_text ir_op
    ldr w0, [x20, #16]
    bl e_hex2
    ir_text ir_ty
    ldr w0, [x20, #24]
    bl e_hex2
    ldr x2, [x20]
    cbnz x2, ir_dump_src
    ir_text ir_lhs
    ldp x0, x1, [x20, #32]
    bl ir_emit_value
    ir_text ir_rhs
    ldp x0, x1, [x20, #48]
    bl ir_emit_value
    b ir_dump_newline
ir_dump_src:
    ir_text ir_src
    ldp x0, x1, [x20, #32]
    bl ir_emit_value
ir_dump_newline:
    mov w0, #10
    bl e_byte
    b ir_dump_advance
ir_dump_nop:
    ir_text ir_nop
ir_dump_advance:
    add x19, x19, #1
    add x20, x20, #IR_RECORD_SIZE
    b ir_dump_next
ir_dump_term:
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbnz x2, flow_dump_next_function
    cbz x25, ir_dump_halt
    cmp x25, #1
    b.eq ir_dump_void
    ir_text ir_return
    mov x0, x26
    mov x1, x27
    bl ir_emit_value
    mov w0, #10
    bl e_byte
    b ir_flush
ir_dump_halt:
    ir_text ir_halt
    b ir_flush
ir_dump_void:
    ir_text ir_void
ir_flush:
.ifdef MLX_CLI
    b cli_publish
.endif
    mov x0, #1
    adrp x1, out_buf@PAGE
    add x1, x1, out_buf@PAGEOFF
    sub x2, x21, x1
    bl mlx_write_all
    mov x0, #0
    mov x16, #1
    svc #0x80

// Validate ignored arithmetic operands too, without adding unused load records.
ir_validate_operands:
    stp x29, x30, [sp, #-16]!
ir_validate_next:
    cbz x0, ir_operands_valid
    str x0, [sp, #0]
    ldr w2, [x0]
    cmp w2, #O_IMM
    b.eq ir_operand_next
    cmp w2, #O_REG
    b.eq ir_operand_next
    cmp w2, #O_ARG
    b.ne Lir_validate_scalar
    bl flow_argument_value
    b ir_operand_next
Lir_validate_scalar:
    bl ir_scalar_symbol
ir_operand_next:
    ldr x0, [sp, #0]
    ldr x0, [x0, #OP_NEXT]
    b ir_validate_next
ir_operands_valid:
    ldr x30, [sp, #8]
    add sp, sp, #16
    ret

// x0=operand or null, x1=last result. Returns (kind, payload) in x0/x1.
ir_lower_value:
    cbz x0, ir_zero_value
    ldr w2, [x0]
    cmp w2, #O_IMM
    b.eq ir_immediate_value
    cmp w2, #O_ARG
    b.eq flow_argument_value
    cmp w2, #O_VAR
    b.eq ir_variable_value
    cmp w2, #O_REG
    b.ne ir_unsupported_error
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbnz x2, flow_accumulator_value
    cmn x1, #1
    b.eq ir_zero_value
    mov x0, #1
    ret
ir_immediate_value:
    ldr x1, [x0, #OP_A]
    mov x0, #0
    ret
ir_zero_value:
    mov x0, #0
    mov x1, #0
    ret

ir_emit_text:
    mov x1, #0
ir_text_length:
    ldrb w2, [x0, x1]
    cbz w2, ir_text_ready
    add x1, x1, #1
    b ir_text_length
ir_text_ready:
    b e_bytes

// (kind, payload) -> i:<signed decimal> or r:<register ID>.
ir_emit_value:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    mov x19, x1
    cmp x0, #0
    mov w2, #'i'
    mov w3, #'r'
    csel w2, w2, w3, eq
    cmp x0, #2
    mov w3, #'a'
    csel w0, w3, w2, eq
    bl e_byte
    mov w0, #':'
    bl e_byte
    mov x0, x19
    bl e_i64
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

ir_unsupported_error:
    adrp x1, Lir_unsupported@PAGE
    add x1, x1, Lir_unsupported@PAGEOFF
    mov x2, #(Lir_unsupported_end - Lir_unsupported)
    b mlx_fatal
ir_capacity_error:
    adrp x1, Lir_capacity@PAGE
    add x1, x1, Lir_capacity@PAGEOFF
    mov x2, #(Lir_capacity_end - Lir_capacity)
    b mlx_fatal

.include "jstar_memory_ir.inc"

.include "jstar_flow_ir.inc"
