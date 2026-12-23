"""Independent executable-format parsing, signatures, and loader fixtures."""

import hashlib
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile

import codegen_support as cg
import native_support as native

TARGETS = {"macho": "arm64", "elf": "x86_64"}


def emit(output, target, source, **kwargs):
    with tempfile.TemporaryFile() as stdin:
        stdin.write(source.encode())
        stdin.seek(0)
        return subprocess.run([str(output / native.STAGES[target])], stdin=stdin,
                              capture_output=True, timeout=10, **kwargs)


def require(condition, message):
    if not condition:
        raise ValueError(message)


def aligned(value, alignment):
    return (value + alignment - 1) // alignment * alignment


def macho(data, body, startup):
    """Read load commands and code-signing structures; never trust their bounds."""
    require(len(data) >= 32, "Truncated Mach-O header")
    fields = struct.unpack_from("<8I", data)
    require(fields[:4] == (0xfeedfacf, 0x100000c, 0, 2), "Mach-O identity")
    _, _, _, _, count, length, flags, reserved = fields
    require((count, length, flags, reserved) == (8, 448, 0x200085, 0), "Mach-O commands/flags")
    require(32 + length <= len(data), "Mach-O command bounds")
    offset, commands, segments = 32, {}, {}
    for _ in range(count):
        require(offset + 8 <= 32 + length, "Missing load command")
        cmd, size = struct.unpack_from("<II", data, offset)
        require(size >= 8 and size % 8 == 0 and offset + size <= 32 + length,
                "Load command bounds/alignment")
        row = data[offset:offset + size]
        if cmd == 0x19:
            require(size >= 72, "Short segment command")
            segment = struct.unpack_from("<16sQQQQIIII", row, 8)
            name = segment[0].rstrip(b"\0")
            require(name not in segments, "Duplicate segment")
            segments[name] = (segment[1:], row[72:])
        else:
            require(cmd not in commands, "Duplicate load command")
            commands[cmd] = row[8:]
        offset += size
    require(offset == 32 + length, "Command size sum")
    require(set(segments) == {b"__PAGEZERO", b"__TEXT", b"__LINKEDIT"}, "Segment inventory")
    require(set(commands) == {0xe, 0xc, 0x80000028, 0x32, 0x1d}, "Command inventory")
    text_size = aligned(0x4000 + len(startup) + len(body), 0x4000)
    signature_size = 124 + (text_size // 4096) * 32
    require(len(data) == text_size + signature_size, "Mach-O file size")
    require(segments[b"__PAGEZERO"] == ((0, 2**32, 0, 0, 0, 0, 0, 0), b""), "PAGEZERO")
    text, section = segments[b"__TEXT"]
    require(text == (2**32, text_size, 0, text_size, 5, 5, 1, 0), "Text geometry/protections")
    require(len(section) == 80, "Section size")
    sec = struct.unpack("<16s16sQQIIIIIIII", section)
    require(sec[:2] == (b"__text".ljust(16, b"\0"), b"__TEXT".ljust(16, b"\0")), "Section names")
    require(sec[2:] == (2**32 + 0x4000, len(startup) + len(body),
                        0x4000, 2, 0, 0, 0x80000400, 0, 0, 0), "Section geometry/flags")
    require(segments[b"__LINKEDIT"] == ((2**32 + text_size,
            aligned(signature_size, 0x4000), text_size, signature_size, 1, 1, 0, 0), b""),
            "Linkedit geometry/protections")
    require(commands[0xe] == struct.pack("<I", 12) + b"/usr/lib/dyld\0".ljust(20, b"\0"), "Dynamic loader")
    require(commands[0xc] == struct.pack("<4I", 24, 0, 0x10000, 0x10000) +
            b"/usr/lib/libSystem.B.dylib\0".ljust(32, b"\0"), "System library")
    require(commands[0x80000028] == struct.pack("<QQ", 0x4000, 0), "Mach-O entrypoint")
    require(commands[0x32] == struct.pack("<4I", 1, 0xb0000, 0xb0000, 0), "Build version")
    require(commands[0x1d] == struct.pack("<II", text_size, signature_size), "Signature bounds")
    require(data[480:0x4000] == bytes(0x4000 - 480), "Header padding")
    require(data[0x4000:0x4000 + len(startup)] == startup, "Mach-O startup instructions")
    end = 0x4000 + len(startup) + len(body)
    require(data[0x4000 + len(startup):end] == body, "Mach-O function payload")
    require(data[end:text_size] == bytes(text_size - end), "Text padding")
    signature = data[text_size:]
    require(struct.unpack_from(">5I", signature) == (0xfade0cc0, signature_size, 1, 0, 20), "SuperBlob")
    directory = signature[20:]
    fields = struct.unpack_from(">9I4B4I4Q", directory)
    require(fields == (0xfade0c02, signature_size - 20, 0x20400, 0x20002,
            104, 88, 0, text_size // 4096, text_size, 32, 2, 0, 12,
            0, 0, 0, 0, 0, 0, text_size, 1), "CodeDirectory fields")
    require(directory[88:104] == b"jasterish\0".ljust(16, b"\0"), "Signature identifier")
    hashes = b"".join(hashlib.sha256(data[at:at + 4096]).digest()
                      for at in range(0, text_size, 4096))
    require(directory[104:] == hashes, "Signature page hashes")
    return {"entry": 0x4000, "signature": text_size, "pages": text_size // 4096}


def elf(data, body, startup):
    require(len(data) >= 64, "Truncated ELF header")
    fields = struct.unpack_from("<16sHHIQQQIHHHHHH", data)
    require(fields[0] == b"\x7fELF\x02\x01\x01" + bytes(9), "ELF identity")
    require(fields[1:] == (2, 62, 1, 0x401000, 64, 0, 0, 64, 56, 2, 0, 0, 0), "ELF header/entrypoint")
    require(len(data) >= 176, "Truncated ELF program headers")
    load = struct.unpack_from("<II6Q", data, fields[5])
    stack = struct.unpack_from("<II6Q", data, fields[5] + fields[9])
    require(load == (1, 5, 0, 0x400000, 0x400000, len(data), len(data), 4096), "ELF load geometry/protections")
    require(stack == (0x6474e551, 6, 0, 0, 0, 0, 0, 16), "ELF non-executable stack")
    require(data[176:4096] == bytes(4096 - 176), "ELF header padding")
    require(data[4096:4096 + len(startup)] == startup, "ELF startup instructions")
    require(data[4096 + len(startup):] == body, "ELF function payload/file size")
    return {"entry": fields[4]}


def prepare(output):
    # The assembler computes the branches to the payload, independently of the
    # production emitter's fixed byte templates.
    starts = {
        "macho": "bl Lbody\nmov x16, #1\nsvc #0x80\nbrk #0\nLbody:",
        "elf": "callq Lbody\nmovq %rax, %rdi\nmovl $60, %eax\nsyscall\nud2\n.org 32, 0x90\nLbody:",
    }
    for target, source in starts.items():
        data = cg.assemble(output, TARGETS[target], source, target + "-startup")
        (output / (target + "-startup.bin")).write_bytes(data)


def run_macho(directory, data, verify=True):
    program = directory / "program.macho"
    program.write_bytes(data)
    program.chmod(0o755)
    if verify:
        native.checked(["codesign", "--verify", "--strict", str(program)])
    return subprocess.run([str(program)], capture_output=True, timeout=10)


def run_elf(directory, data):
    program = directory / "program.elf"
    program.write_bytes(data)
    entry = struct.unpack_from("<Q", data, 24)[0]
    fixture = f".equ MLX_ELF_INPUT, 1\n.equ MLX_ELF_ENTRY, {entry}\n"
    fixture += (native.ROOT / "test/codegen_boot_x86.s").read_text()
    boot = cg.assemble(directory, "x86_64", fixture, "elf-boot")
    require(len(boot) == 512 and boot[-2:] == b"\x55\xaa", "ELF fixture boot sector")
    image = directory / "elf-boot.img"
    image.write_bytes(boot)
    log = directory / "elf-exceptions.log"
    # This is QEMU's ELF segment loader, not force-raw payload injection. The
    # assembly boot adapter supplies only the Linux exit syscall, not a kernel.
    command = [shutil.which("qemu-system-x86_64"), "-machine", "pc,accel=tcg",
               "-m", "16M", "-nodefaults", "-no-user-config", "-display", "none",
               "-monitor", "none", "-serial", "none", "-nic", "none", "-no-reboot",
               "-drive", f"file={image},format=raw,if=floppy,readonly=on",
               "-device", f"loader,file={program}", "-debugcon", "stdio",
               "-global", "isa-debugcon.iobase=0xe9",
               "-device", "isa-debug-exit,iobase=0xf4,iosize=1", "-d", "int", "-D", str(log)]
    result = subprocess.run(command, capture_output=True, timeout=10)
    return result, log.read_text() if log.exists() else ""
