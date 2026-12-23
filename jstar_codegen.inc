// Jasterish phase 11: materialized straight-line IR -> native function bytes.
// Both compiler executables run on ARM64 macOS; only emitted instructions differ.
.equ MLX_EMIT_MACHINE_CODE, 1
.include "jstar_ir_arm64.s"

// Emit a constant little-endian instruction sequence (up to eight bytes).
.macro cg_code value, length
    movz x0, #((\value) & 0xffff)
    movk x0, #(((\value) >> 16) & 0xffff), lsl #16
    movk x0, #(((\value) >> 32) & 0xffff), lsl #32
    movk x0, #(((\value) >> 48) & 0xffff), lsl #48
    mov x1, #\length
    bl cg_little_endian
.endm

.macro cg_template first, last
    adrp x0, \first@PAGE
    add x0, x0, \first@PAGEOFF
    adrp x1, \last@PAGE
    add x1, x1, \last@PAGEOFF
    sub x1, x1, x0
    bl e_bytes
.endm

.section __DATA,__bss
.align 3
cg_spill_bytes: .zero 8
cg_local_bytes: .zero 8
.section __TEXT,__text,regular,pure_instructions
.align 4
run_codegen:
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    cbnz x2, flow_codegen_begin
    // IR lowering has already validated the complete input. x25..x27 hold
    // the selected return. Allocate all virtual registers before emission.
    lsl x24, x23, #3
    add x24, x24, #15
    and x24, x24, #-16
    adrp x0, cg_spill_bytes@PAGE
    str x24, [x0, cg_spill_bytes@PAGEOFF]
    adrp x0, ir_memory_bytes@PAGE
    ldr x1, [x0, ir_memory_bytes@PAGEOFF]
    add x1, x1, #15
    and x1, x1, #-16
    adrp x0, cg_local_bytes@PAGE
    str x1, [x0, cg_local_bytes@PAGEOFF]
    add x24, x24, x1
    mov x19, x28
    mov x20, x22
    adrp x21, out_buf@PAGE
    add x21, x21, out_buf@PAGEOFF
    bl cg_prologue
cg_next:
    cbz x20, cg_return
    bl cg_instruction
    add x19, x19, #IR_RECORD_SIZE
    sub x20, x20, #1
    b cg_next
cg_return:
    mov x0, #0
    mov x1, #0
    cmp x25, #2
    b.ne cg_return_ready
    mov x0, x26
    mov x1, x27
cg_return_ready:
    mov x2, #0
    bl cg_value
    bl cg_epilogue
.ifdef MLX_PACKAGE_EXECUTABLE
    b run_packager
.else
    b ir_flush
.endif

// x0=value, x1=byte count. e_byte checks capacity; no stdout until ir_flush.
// Scratch x0..x3, x6, x7. Preserve all compiler state and value-emitter scratch.
cg_u32:
    mov x1, #4
    b cg_little_endian
cg_u64:
    mov x1, #8
cg_little_endian:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x6, x0
    mov x7, x1
cg_byte_next:
    cbz x7, cg_bytes_done
    mov w0, w6
    bl e_byte
    lsr x6, x6, #8
    sub x7, x7, #1
    b cg_byte_next
cg_bytes_done:
    ldp x29, x30, [sp], #16
    ret

// Exclusive unsigned index bound: prohibit negative indices and scaling overflow.
// Input host x16=element width (1,2,4,8); output x1=min(2^63, 2^64/width).
cg_memory_index_limit:
    mov x1, #0x8000000000000000
    cmp x16, #2
    b.ls Lcg_index_limit_done
    lsr x1, x1, #1
    cmp x16, #4
    b.eq Lcg_index_limit_done
    lsr x1, x1, #1
Lcg_index_limit_done:
    ret

.ifdef MLX_CLI
.include "jstar_codegen_a64.inc"
.include "jstar_codegen_x64.inc"
.else
.ifdef MLX_CODEGEN_ARM64
.include "jstar_codegen_a64.inc"
.else
.include "jstar_codegen_x64.inc"
.endif
.endif

// The unified CLI selects a validated target once. Standalone stages keep
// compile-time selection and exactly the same emitted bytes.
.macro cg_select arm, x86
.ifdef MLX_CLI
    adrp x4, cli_target@PAGE
    ldr w4, [x4, cli_target@PAGEOFF]
    cmp w4, #1
    b.eq \arm
    b \x86
.else
.ifdef MLX_CODEGEN_ARM64
    b \arm
.else
    b \x86
.endif
.endif
.endm
.section __TEXT,__text,regular,pure_instructions
.align 2
cg_prologue:
    cg_select cg_a64_prologue, cg_x64_prologue
cg_epilogue:
    cg_select cg_a64_epilogue, cg_x64_epilogue
cg_value:
    cg_select cg_a64_value, cg_x64_value
cg_instruction:
    cg_select cg_a64_instruction, cg_x64_instruction
.ifdef MLX_CLI
run_packager:
    cg_select run_macho_packager, run_elf_packager
.endif

// Vreg slots shift by two words in structured frames (accumulator and depth).
cg_slot:
    adrp x2, flow_mode@PAGE
    ldr x2, [x2, flow_mode@PAGEOFF]
    add x0, x0, x2, lsl #1
    ret
.include "jstar_flow_codegen.inc"
