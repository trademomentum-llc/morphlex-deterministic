// Unified ARM64/macOS Jasterish compiler, implemented entirely in assembly.
.equ MLX_CLI, 1
.equ MLX_PACKAGE_EXECUTABLE, 1
.include "jstar_codegen.inc"
.include "jstar_package.inc"
.include "sha256_arm64.inc"
.include "jstar_macho.inc"
.include "jstar_elf.inc"
.include "jasterish_cli.inc"
