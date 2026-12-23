// Test-only driver for the exact production SHA-256 implementation.
.section __TEXT,__text,regular,pure_instructions
.global _main
.align 2
_main:
    mov x0, #0
    adrp x1, Lsha_input@PAGE
    add x1, x1, Lsha_input@PAGEOFF
    mov x2, #0x100000
    bl mlx_read_once
    mov x1, x0
    adrp x0, Lsha_input@PAGE
    add x0, x0, Lsha_input@PAGEOFF
    adrp x2, Lsha_output@PAGE
    add x2, x2, Lsha_output@PAGEOFF
    bl mlx_sha256
    mov x0, #1
    adrp x1, Lsha_output@PAGE
    add x1, x1, Lsha_output@PAGEOFF
    mov x2, #32
    bl mlx_write_all
    mov x0, #0
    mov x16, #1
    svc #0x80
.include "native_io.inc"
.include "sha256_arm64.inc"
.zerofill __DATA,__bss,Lsha_input,1048576,4
.zerofill __DATA,__bss,Lsha_output,32,4
