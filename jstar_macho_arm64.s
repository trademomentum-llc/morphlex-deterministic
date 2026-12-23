// Jasterish -> directly launchable ARM64 Mach-O, including ad-hoc signature.
.equ MLX_CODEGEN_ARM64, 1
.equ MLX_PACKAGE_EXECUTABLE, 1
.include "jstar_codegen.inc"
.include "jstar_package.inc"
.include "sha256_arm64.inc"

.include "jstar_macho.inc"

.section __TEXT,__text,regular,pure_instructions
.align 2
run_packager:
    b run_macho_packager
