// Jasterish -> ELF64 x86-64 process image (Linux exit ABI profile).
.equ MLX_PACKAGE_EXECUTABLE, 1
.include "jstar_codegen.inc"
.include "jstar_package.inc"

.include "jstar_elf.inc"

.section __TEXT,__text,regular,pure_instructions
.align 2
run_packager:
    b run_elf_packager
