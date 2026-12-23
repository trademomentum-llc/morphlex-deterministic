// File-oriented ARM64/macOS driver. All OS calls are direct Darwin syscalls.
// State lives outside compiler registers; compilation reuses x19..x28 freely.
.equ CLI_SOURCE, 0
.equ CLI_OUTPUT, 8
.equ CLI_SOURCE_FD, 16
.equ CLI_DIR_FD, 24
.equ CLI_STAGE_FD, 32
.equ CLI_STAGE_OWNED, 40
.equ CLI_SOURCE_DEV, 48
.equ CLI_SOURCE_INO, 56
.equ CLI_BASENAME, 64

.macro cli_address reg, label
    adrp \reg, \label@PAGE
    add \reg, \reg, \label@PAGEOFF
.endm
.macro cli_match literal, destination
    mov x0, x21
    cli_address x1, \literal
    bl cli_streq
    cbnz w0, \destination
.endm
.macro cli_fail message
    cli_address x1, \message
    mov x2, #(\message\()_end - \message)
    b cli_error
.endm

.section __TEXT,__text,regular,pure_instructions
.align 2
cli_main:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    cli_address x28, cli_state
    mov x19, x0
    mov x20, x1
    cmp x19, #2
    b.lo cli_bad_arguments
    ldr x21, [x20, #8]
    cmp x19, #2
    b.ne Lcli_build_command
    cli_match Lcli_help_option, cli_help
    cli_match Lcli_short_help, cli_help
    cli_match Lcli_version_option, cli_version
Lcli_build_command:
    mov x0, x21
    cli_address x1, Lcli_build_word
    bl cli_streq
    cbz w0, cli_bad_arguments
    add x20, x20, #16
    sub x19, x19, #2
    cmp x19, #1
    b.ne Lcli_arguments
    ldr x21, [x20]
    cli_match Lcli_help_option, cli_help
    cli_match Lcli_short_help, cli_help
Lcli_arguments:
    mov x24, #0                     // options ended by --
Lcli_argument:
    cbz x19, Lcli_arguments_done
    ldr x21, [x20], #8
    sub x19, x19, #1
    ldrb w0, [x21]
    cbz w0, cli_bad_arguments
    cbnz x24, Lcli_source_argument
    cli_match Lcli_end_options, Lcli_options_done
    cli_match Lcli_target_option, Lcli_target_argument
    cli_match Lcli_output_option, Lcli_output_argument
    ldrb w0, [x21]
    cmp w0, #'-'
    b.eq cli_bad_arguments
Lcli_source_argument:
    ldr x0, [x28, #CLI_SOURCE]
    cbnz x0, cli_bad_arguments
    str x21, [x28, #CLI_SOURCE]
    b Lcli_argument
Lcli_options_done:
    mov x24, #1
    b Lcli_argument
Lcli_target_argument:
    cli_address x0, cli_target
    ldr w0, [x0]
    cbnz w0, cli_bad_arguments
    bl cli_take_value
    cli_match Lcli_arm_target, Lcli_arm_selected
    cli_match Lcli_x86_target, Lcli_x86_selected
    b cli_bad_target
Lcli_arm_selected:
    mov w0, #1
    b Lcli_target_selected
Lcli_x86_selected:
    mov w0, #2
Lcli_target_selected:
    cli_address x1, cli_target
    str w0, [x1]
    b Lcli_argument
Lcli_output_argument:
    ldr x0, [x28, #CLI_OUTPUT]
    cbnz x0, cli_bad_arguments
    bl cli_take_value
    str x21, [x28, #CLI_OUTPUT]
    b Lcli_argument
Lcli_arguments_done:
    ldr x0, [x28, #CLI_SOURCE]
    cbz x0, cli_bad_arguments
    ldr x0, [x28, #CLI_OUTPUT]
    cbz x0, cli_bad_arguments
    cli_address x1, cli_target
    ldr w1, [x1]
    cbz w1, cli_bad_arguments
    bl cli_split_output

    // O_RDONLY | O_NONBLOCK | O_CLOEXEC. A FIFO cannot block before fstat.
    ldr x0, [x28, #CLI_SOURCE]
    mov w1, #4
    movk w1, #0x100, lsl #16
    mov x2, #0
    mov x16, #5
    bl cli_syscall
    b.cs cli_open_source_error
    str x0, [x28, #CLI_SOURCE_FD]
    cli_address x1, Lcli_stat
    mov x16, #339                   // fstat64
    bl cli_syscall
    b.cs cli_source_stat_error
    cli_address x1, Lcli_stat
    ldrh w2, [x1, #4]               // stat64: dev32, mode16, nlink16, ino64
    and w2, w2, #0xf000
    cmp w2, #8, lsl #12             // S_IFREG
    b.ne cli_source_type_error
    ldr w2, [x1]
    str x2, [x28, #CLI_SOURCE_DEV]
    ldr x2, [x1, #8]
    str x2, [x28, #CLI_SOURCE_INO]
    mov x23, #0
    cli_address x25, input_buf
Lcli_read:
    mov x2, #INPUT_BUF_SIZE
    sub x2, x2, x23
    cbz x2, Lcli_probe_eof
    ldr x0, [x28, #CLI_SOURCE_FD]
    add x1, x25, x23
    mov x16, #3
    bl cli_syscall
    b.cc Lcli_read_result
    cmp x0, #4                     // EINTR
    b.eq Lcli_read
    b cli_read_error
Lcli_read_result:
    cbz x0, Lcli_source_loaded
    add x23, x23, x0
    b Lcli_read
Lcli_probe_eof:
    ldr x0, [x28, #CLI_SOURCE_FD]
    cli_address x1, Lcli_extra_byte
    mov x2, #1
    mov x16, #3
    bl cli_syscall
    b.cc Lcli_probe_result
    cmp x0, #4
    b.eq Lcli_probe_eof
    b cli_read_error
Lcli_probe_result:
    cbnz x0, cli_input_limit_error
Lcli_source_loaded:
    ldr x0, [x28, #CLI_SOURCE_FD]
    mov x1, #-1
    str x1, [x28, #CLI_SOURCE_FD]
    mov x16, #6
    bl cli_syscall
    b.cs cli_source_close_error
    mov x0, x23
    b typed_input_ready

// Consume one nonempty option value; x19/x20 are the argument iterator.
cli_take_value:
    cbz x19, cli_bad_arguments
    ldr x21, [x20], #8
    sub x19, x19, #1
    ldrb w0, [x21]
    cbz w0, cli_bad_arguments
    ret

// Split OUTPUT into a bounded parent path and basename without touching disk.
cli_split_output:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    mov x2, #0
    mov x3, #-1
Lcli_path_scan:
    cmp x2, #1024
    b.hs cli_output_path_error
    ldrb w4, [x0, x2]
    cbz w4, Lcli_path_scanned
    cmp w4, #'/'
    csel x3, x2, x3, eq
    add x2, x2, #1
    b Lcli_path_scan
Lcli_path_scanned:
    cbz x2, cli_output_path_error
    sub x4, x2, #1
    cmp x3, x4
    b.eq cli_output_path_error       // trailing slash
    add x4, x3, #1
    add x4, x0, x4
    str x4, [x28, #CLI_BASENAME]
    cli_address x1, Lcli_parent
    cmn x3, #1
    b.ne Lcli_parent_copy
    mov w4, #'.'
    strb w4, [x1]
    strb wzr, [x1, #1]
    b Lcli_basename_check
Lcli_parent_copy:
    cmp x3, #0
    csinc x3, x3, xzr, ne           // /foo has parent length one
    mov x2, #0
Lcli_parent_byte:
    cmp x2, x3
    b.eq Lcli_parent_end
    ldrb w4, [x0, x2]
    strb w4, [x1, x2]
    add x2, x2, #1
    b Lcli_parent_byte
Lcli_parent_end:
    strb wzr, [x1, x2]
Lcli_basename_check:
    ldr x0, [x28, #CLI_BASENAME]
    cli_address x1, Lcli_dot
    bl cli_streq
    cbnz w0, cli_output_path_error
    ldr x0, [x28, #CLI_BASENAME]
    cli_address x1, Lcli_dotdot
    bl cli_streq
    cbnz w0, cli_output_path_error
    ldp x29, x30, [sp], #16
    ret

// Called only after a complete executable exists at out_buf..x21.
cli_publish:
    cli_address x28, cli_state
    cli_address x25, out_buf
    sub x26, x21, x25
    cli_address x0, Lcli_parent
    movz w1, #0x110, lsl #16        // O_DIRECTORY | O_CLOEXEC | O_RDONLY
    mov x2, #0
    mov x16, #5
    bl cli_syscall
    b.cs cli_open_directory_error
    str x0, [x28, #CLI_DIR_FD]
    ldr x1, [x28, #CLI_BASENAME]
    cli_address x2, Lcli_stat
    mov x3, #0x20                  // AT_SYMLINK_NOFOLLOW
    mov x16, #470
    bl cli_syscall
    b.cc Lcli_existing_output
    cmp x0, #2                     // ENOENT is the only accepted stat failure
    b.ne cli_output_stat_error
    b Lcli_create_stage
Lcli_existing_output:
    cli_address x1, Lcli_stat
    ldrh w2, [x1, #4]
    and w2, w2, #0xf000
    cmp w2, #8, lsl #12
    b.ne cli_output_type_error
    ldr w2, [x1]
    ldr w3, [x28, #CLI_SOURCE_DEV]
    cmp w2, w3
    b.ne Lcli_create_stage
    ldr x2, [x1, #8]
    ldr x3, [x28, #CLI_SOURCE_INO]
    cmp x2, x3
    b.eq cli_output_alias_error
Lcli_create_stage:
    mov x16, #20                   // process ID, not an output-file identifier
    bl cli_syscall
    cli_address x1, Lcli_stage_name
    add x1, x1, #11
    mov x2, #8
    bl cli_hex
    mov x23, #0
Lcli_stage_attempt:
    cmp x23, #128
    b.hs cli_stage_exhausted_error
    mov x0, x23
    cli_address x1, Lcli_stage_name
    add x1, x1, #20
    mov x2, #2
    bl cli_hex
    // A requested basename equal to this candidate must never become staging.
    cli_address x0, Lcli_stage_name
    ldr x1, [x28, #CLI_BASENAME]
    bl cli_streq
    cbnz w0, Lcli_stage_collision
    ldr x0, [x28, #CLI_DIR_FD]
    cli_address x1, Lcli_stage_name
    mov w2, #0xb01                 // WRONLY | NOFOLLOW | CREAT | EXCL
    movk w2, #0x100, lsl #16        // CLOEXEC
    mov x3, #0600
    mov x16, #463
    bl cli_syscall
    b.cc Lcli_stage_created
    cmp x0, #17                    // EEXIST
    b.ne cli_stage_create_error
Lcli_stage_collision:
    add x23, x23, #1
    b Lcli_stage_attempt
Lcli_stage_created:
    str x0, [x28, #CLI_STAGE_FD]
    mov x1, #1
    str x1, [x28, #CLI_STAGE_OWNED]
    mov x1, x25
    mov x2, x26
    bl cli_write_all
    cbnz x0, cli_output_write_error
    ldr x0, [x28, #CLI_STAGE_FD]
    mov x1, #0700
    mov x16, #124                  // fchmod
    bl cli_syscall
    b.cs cli_output_mode_error
    ldr x0, [x28, #CLI_STAGE_FD]
    mov x16, #95                   // fsync
    bl cli_syscall
    b.cs cli_output_sync_error
    ldr x0, [x28, #CLI_STAGE_FD]
    mov x1, #-1                    // never retry an ambiguous close
    str x1, [x28, #CLI_STAGE_FD]
    mov x16, #6
    bl cli_syscall
    b.cs cli_output_close_error
    ldr x0, [x28, #CLI_DIR_FD]
    cli_address x1, Lcli_stage_name
    mov x2, x0
    ldr x3, [x28, #CLI_BASENAME]
    mov x16, #465                  // renameat: commit the completed file
    bl cli_syscall
    b.cs cli_output_rename_error
    str xzr, [x28, #CLI_STAGE_OWNED]
    // No failure can be reported after publication; exit closes the directory.
    mov x0, #0
    b cli_exit

// x0=fd, x1=bytes, x2=len; return 0 or positive errno. No fatal side effects.
cli_write_all:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    str x21, [sp, #-16]!
    mov x19, x0
    mov x20, x1
    mov x21, x2
Lcli_write:
    cbz x21, Lcli_write_done
    mov x0, x19
    mov x1, x20
    mov x2, x21
    mov x16, #4
    bl cli_syscall
    b.cc Lcli_write_progress
    cmp x0, #4
    b.eq Lcli_write
    b Lcli_write_return
Lcli_write_progress:
    cbz x0, Lcli_write_zero
    cmp x0, x21
    b.hi Lcli_write_zero
    add x20, x20, x0
    sub x21, x21, x0
    b Lcli_write
Lcli_write_zero:
    mov x0, #5                     // EIO; zero progress is not success
    b Lcli_write_return
Lcli_write_done:
    mov x0, #0
Lcli_write_return:
    ldr x21, [sp], #16
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

// All driver syscalls share this tiny boundary for test-only fault adapters.
// Production builds contain no adapter or subprocess calls.
cli_syscall:
    svc #0x80
    ret

// Leaf helpers: exact NUL-terminated equality; fixed-width hexadecimal digits.
cli_streq:
    ldrb w2, [x0], #1
    ldrb w3, [x1], #1
    cmp w2, w3
    b.ne Lcli_not_equal
    cbnz w2, cli_streq
    mov w0, #1
    ret
Lcli_not_equal:
    mov w0, #0
    ret
cli_hex:
    cli_address x4, Lcli_digits
Lcli_hex_digit:
    sub x2, x2, #1
    and x3, x0, #15
    ldrb w3, [x4, x3]
    strb w3, [x1, x2]
    lsr x0, x0, #4
    cbnz x2, Lcli_hex_digit
    ret

cli_help:
    cli_address x1, Lcli_help
    mov x2, #(Lcli_help_end - Lcli_help)
    b cli_information
cli_version:
    cli_address x1, Lcli_version
    mov x2, #(Lcli_version_end - Lcli_version)
cli_information:
    mov x0, #1
    bl cli_write_all
    cbnz x0, cli_stdout_error
    mov x0, #0
    b cli_exit

// Fatal driver path. Preserve the diagnostic across best-effort cleanup.
cli_error:
    mov x25, x1
    mov x26, x2
    bl cli_cleanup
    mov x27, x0
    mov x0, #2
    mov x1, x25
    mov x2, x26
    bl cli_write_all
    cbz x27, Lcli_error_exit
    mov x0, #2
    cli_address x1, Lcli_cleanup_message
    mov x2, #(Lcli_cleanup_message_end - Lcli_cleanup_message)
    bl cli_write_all
    mov x0, #2
    cli_address x1, Lcli_stage_name
    mov x2, #26
    bl cli_write_all
    mov x0, #2
    cli_address x1, Lcli_newline
    mov x2, #1
    bl cli_write_all
Lcli_error_exit:
    mov x0, #2
cli_exit:
    mov x16, #1
    svc #0x80

// Release only owned resources. Return 1 if an owned staging name remains.
cli_cleanup:
    stp x29, x30, [sp, #-16]!
    mov x29, sp
    stp x19, x20, [sp, #-16]!
    mov x19, #0
    ldr x0, [x28, #CLI_SOURCE_FD]
    tbnz x0, #63, Lcli_cleanup_stage_fd
    mov x1, #-1
    str x1, [x28, #CLI_SOURCE_FD]
    mov x16, #6
    bl cli_syscall
Lcli_cleanup_stage_fd:
    ldr x0, [x28, #CLI_STAGE_FD]
    tbnz x0, #63, Lcli_cleanup_name
    mov x1, #-1
    str x1, [x28, #CLI_STAGE_FD]
    mov x16, #6
    bl cli_syscall
Lcli_cleanup_name:
    ldr x0, [x28, #CLI_STAGE_OWNED]
    cbz x0, Lcli_cleanup_directory
    ldr x0, [x28, #CLI_DIR_FD]
    cli_address x1, Lcli_stage_name
    mov x2, #0
    mov x16, #472
    bl cli_syscall
    cset x19, cs
Lcli_cleanup_directory:
    ldr x0, [x28, #CLI_DIR_FD]
    tbnz x0, #63, Lcli_cleanup_done
    mov x1, #-1
    str x1, [x28, #CLI_DIR_FD]
    mov x16, #6
    bl cli_syscall
Lcli_cleanup_done:
    mov x0, x19
    ldp x19, x20, [sp], #16
    ldp x29, x30, [sp], #16
    ret

cli_bad_arguments:          cli_fail Lcli_usage_error
cli_bad_target:             cli_fail Lcli_target_error
cli_open_source_error:      cli_fail Lcli_source_open_message
cli_source_stat_error:      cli_fail Lcli_source_stat_message
cli_source_type_error:      cli_fail Lcli_source_type_message
cli_read_error:             cli_fail Lcli_read_message
cli_input_limit_error:      cli_fail Lcli_limit_message
cli_source_close_error:     cli_fail Lcli_source_close_message
cli_output_path_error:      cli_fail Lcli_path_message
cli_open_directory_error:   cli_fail Lcli_directory_message
cli_output_stat_error:      cli_fail Lcli_stat_message
cli_output_type_error:      cli_fail Lcli_type_message
cli_output_alias_error:     cli_fail Lcli_alias_message
cli_stage_create_error:     cli_fail Lcli_stage_message
cli_stage_exhausted_error:  cli_fail Lcli_collision_message
cli_output_write_error:     cli_fail Lcli_write_message
cli_output_mode_error:      cli_fail Lcli_mode_message
cli_output_sync_error:      cli_fail Lcli_sync_message
cli_output_close_error:     cli_fail Lcli_close_message
cli_output_rename_error:    cli_fail Lcli_rename_message
cli_stdout_error:           cli_fail Lcli_stdout_message

.section __TEXT,__const
Lcli_build_word:     .asciz "build"
Lcli_help_option:    .asciz "--help"
Lcli_short_help:     .asciz "-h"
Lcli_version_option: .asciz "--version"
Lcli_end_options:    .asciz "--"
Lcli_target_option:  .asciz "--target"
Lcli_output_option:  .asciz "-o"
Lcli_arm_target:     .asciz "arm64-macos"
Lcli_x86_target:     .asciz "x86_64-linux"
Lcli_dot:           .asciz "."
Lcli_dotdot:        .asciz ".."
Lcli_digits:        .ascii "0123456789abcdef"
Lcli_newline:       .ascii "\n"
Lcli_version:       .ascii "jasterish 0.1.0 (assembly bootstrap)\n"
Lcli_version_end:
Lcli_help:
    .ascii "Jasterish assembly compiler\n\n"
    .ascii "Usage: jasterish build SOURCE --target TARGET -o OUTPUT\n"
    .ascii "       jasterish --help | -h | --version\n\n"
    .ascii "Targets: arm64-macos    ARM64 Mach-O with ad-hoc signature\n"
    .ascii "         x86_64-linux   x86-64 ELF using the Linux exit ABI\n\n"
    .ascii "Build options may precede or follow SOURCE. Use -- before a dash-prefixed source.\n"
    .ascii "Reads one regular source file completely (maximum 262144 bytes).\n"
    .ascii "Supports arithmetic and returns; broader language features are still in development.\n"
    .ascii "Successful builds atomically replace regular OUTPUT with mode 0700.\n"
    .ascii "Source aliases and output symlinks are rejected. Generated programs are not run.\n"
    .ascii "Build success is silent and returns 0; detected errors return 2.\n"
Lcli_help_end:

.macro cli_message label, text
\label: .ascii "jasterish: \text\n"
\label\()_end:
.endm
cli_message Lcli_usage_error, "invalid arguments; use --help"
cli_message Lcli_target_error, "target must be arm64-macos or x86_64-linux"
cli_message Lcli_source_open_message, "cannot open source file"
cli_message Lcli_source_stat_message, "cannot inspect source file"
cli_message Lcli_source_type_message, "source must be a regular file"
cli_message Lcli_read_message, "source read failed"
cli_message Lcli_limit_message, "source exceeds 262144 bytes"
cli_message Lcli_source_close_message, "source close failed"
cli_message Lcli_path_message, "invalid output path"
cli_message Lcli_directory_message, "cannot open output directory"
cli_message Lcli_stat_message, "cannot inspect output path"
cli_message Lcli_type_message, "output must be a regular file, not a symlink"
cli_message Lcli_alias_message, "output aliases the source file"
cli_message Lcli_stage_message, "cannot create output staging file"
cli_message Lcli_collision_message, "output staging names exhausted"
cli_message Lcli_write_message, "output write failed"
cli_message Lcli_mode_message, "cannot make output executable"
cli_message Lcli_sync_message, "cannot sync output"
cli_message Lcli_close_message, "cannot close output"
cli_message Lcli_rename_message, "cannot publish output"
cli_message Lcli_stdout_message, "stdout write failed"
Lcli_cleanup_message: .ascii "jasterish: failed to remove staging file in output directory: "
Lcli_cleanup_message_end:

.section __DATA,__data
.align 3
cli_state:
    .quad 0, 0, -1, -1, -1, 0, 0, 0, 0
cli_target:
    .quad 0
Lcli_stage_name:
    .asciz ".jasterish-00000000-00.tmp"
.zerofill __DATA,__bss,Lcli_parent,1024,4
.zerofill __DATA,__bss,Lcli_stat,512,4
.zerofill __DATA,__bss,Lcli_extra_byte,1,0
