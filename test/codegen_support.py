"""Independent assembler and execution fixtures for generated function bodies."""

from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile

import native_support as native

TARGETS = ("arm64", "x86_64")
MIN_QEMU = (11, 1, 4)  # Reviewed against public advisories on 2026-12-15.


def emit(output, target, source):
    with tempfile.TemporaryFile() as stdin:
        stdin.write(source.encode())
        stdin.seek(0)
        return subprocess.run([str(output / native.STAGES["code_" + target])],
                              stdin=stdin, capture_output=True, timeout=5)


def object_text(path):
    """Extract a relocation-free __text section from an assembler Mach-O object."""
    data = path.read_bytes()
    if struct.unpack_from("<I", data)[0] != 0xfeedfacf:
        raise ValueError("Expected a little-endian Mach-O 64-bit object")
    count = struct.unpack_from("<I", data, 16)[0]
    offset = 32
    for _ in range(count):
        command, size = struct.unpack_from("<II", data, offset)
        if command == 0x19:
            sections = struct.unpack_from("<I", data, offset + 64)[0]
            for index in range(sections):
                fields = struct.unpack_from("<16s16sQQIIIIIIII", data,
                                            offset + 72 + index * 80)
                if fields[0].rstrip(b"\0") == b"__text":
                    if fields[7] != 0:
                        raise ValueError("Unexpected relocation in code fixture")
                    return data[fields[4]:fields[4] + fields[3]]
        offset += size
    raise ValueError("Missing __text section")


def assemble(directory, target, source, stem="oracle"):
    path = directory / (stem + ".s")
    path.write_text(".text\n" + source + "\n")
    obj = path.with_suffix(".o")
    native.checked(["as", "-arch", target, "-o", str(obj), str(path)])
    return object_text(obj)


def reference_ir(output, source):
    import memory_support as memory
    import flow_support
    statements = memory.typed_statements(output, source)
    if flow_support.required(statements):
        return flow_support.Program(statements)
    dump = native.execute([str(output / "reference-oracle"), "ir"], source,
                          allowed_stderr_prefix="Parse warning: ")
    lines = dump.splitlines()
    count = int(lines[1].split("next=")[1])
    records = []
    for line in lines[3:-1]:
        if line == "nop":
            records.append({"kind": "nop"})
            continue
        fields = dict(field.split("=", 1) for field in line.split()[1:])
        records.append({"kind": line.split()[0], **fields})
    term = lines[-1].split()[1]
    return count, records, "i:0" if term == "-" else term


def arithmetic_result(ir):
    """Language arithmetic specification, independent of instruction encoding."""
    if hasattr(ir, "functions"):
        return ir.evaluate()
    registers = {}

    def value(operand):
        kind, payload = operand.split(":")
        return int(payload) if kind == "i" else registers[int(payload)]

    def signed(number):
        return (number + 2**63) % 2**64 - 2**63

    for row in ir[1]:
        if row["kind"] == "nop":
            continue
        if row["kind"] == "un":
            result = -value(row["src"])
        else:
            left, right = value(row["lhs"]), value(row["rhs"])
            operator = int(row["op"], 16)
            if operator == 0:
                result = left + right
            elif operator == 1:
                result = left - right
            elif operator == 2:
                result = left * right
            else:
                if right == 0 or (left == -(2**63) and right == -1):
                    raise ArithmeticError("Invalid signed division")
                result = abs(left) // abs(right)
                if (left < 0) != (right < 0):
                    result = -result
        registers[int(row["dest"])] = signed(result)
    return value(ir[2]) & (2**64 - 1)


def assembly_oracle(target, ir):
    """Symbolic assembly from independently lowered IR; the assembler encodes it."""
    if hasattr(ir, "functions"):
        import flow_support
        return flow_support.assembly(target, ir)
    frame = ((ir[0] * 8 + 15) // 16) * 16
    if target == "arm64":
        lines = ["stp x29, x30, [sp, #-16]!", "mov x29, sp",
                 f"sub sp, sp, #{frame >> 12}, lsl #12",
                 f"sub sp, sp, #{frame & 4095}"]
    else:
        lines = ["pushq %rbp", "movq %rsp, %rbp", f"subq ${frame}, %rsp"]

    def load(operand, register):
        kind, payload = operand.split(":")
        number = int(payload)
        if target == "arm64":
            if kind == "r":
                return [f"ldr {register}, [sp, #{number * 8}]"]
            number &= 2**64 - 1
            return [f"{'movz' if shift == 0 else 'movk'} {register}, "
                    f"#{(number >> shift) & 65535}, lsl #{shift}"
                    for shift in (0, 16, 32, 48)]
        if kind == "r":
            return [f"movq {number * 8}(%rsp), %{register}"]
        return [f"movabsq ${number}, %{register}"]

    for index, row in enumerate(ir[1]):
        if row["kind"] == "nop":
            lines.append("nop")
            continue
        unary = row["kind"] == "un"
        lines += load(row["src"] if unary else row["lhs"],
                      "x9" if target == "arm64" else "rax")
        if not unary:
            lines += load(row["rhs"], "x10" if target == "arm64" else "rcx")
        op = int(row["op"], 16)
        if target == "arm64":
            if unary:
                lines.append("neg x9, x9")
            elif op < 3:
                lines.append(["add", "sub", "mul"][op] + " x9, x9, x10")
            else:
                lines += [f"cbnz x10, Lnonzero{index}", "brk #0",
                          f"Lnonzero{index}:", "mov x11, #0x8000000000000000",
                          "cmp x9, x11", f"b.ne Ldivide{index}", "cmn x10, #1",
                          f"b.ne Ldivide{index}", "brk #0", f"Ldivide{index}:",
                          "sdiv x9, x9, x10"]
            lines.append(f"str x9, [sp, #{int(row['dest']) * 8}]")
        else:
            if unary:
                lines.append("negq %rax")
            elif op < 3:
                lines.append(["addq", "subq", "imulq"][op] + " %rcx, %rax")
            else:
                lines += ["cqto", "idivq %rcx"]
            lines.append(f"movq %rax, {int(row['dest']) * 8}(%rsp)")
    lines += load(ir[2], "x0" if target == "arm64" else "rax")
    lines += (["mov sp, x29", "ldp x29, x30, [sp], #16", "ret"]
              if target == "arm64" else ["leave", "ret"])
    return "\n".join(lines)


def prepare(output):
    qemu = shutil.which("qemu-system-x86_64")
    if qemu is None:
        raise RuntimeError("Required x86-64 execution tool qemu-system-x86_64 is missing")
    version = native.checked([qemu, "--version"])
    match = re.search(r"version (\d+)\.(\d+)\.(\d+)(?=\s|$)", version)
    if not match or tuple(map(int, match.groups())) < MIN_QEMU:
        raise RuntimeError("QEMU 11.1.4 or newer is required by the reviewed security baseline")
    boot = assemble(output, "x86_64", (native.ROOT / "test/codegen_boot_x86.s").read_text(),
                    "codegen-boot")
    if len(boot) != 512 or boot[-2:] != b"\x55\xaa":
        raise RuntimeError("Invalid x86-64 execution fixture boot sector")
    (output / "codegen-boot.img").write_bytes(boot)
    return {"qemu": str(Path(qemu).resolve()), "qemu_version": match.group(0),
            "qemu_security_review": "2026-12-15", "qemu_minimum": ".".join(map(str, MIN_QEMU))}


def run_arm64(directory, code):
    payload = directory / "payload.bin"
    payload.write_bytes(code)
    driver = (native.ROOT / "test/codegen_call_arm64.s").read_text()
    driver += '\n.align 2\ngenerated_code:\n.incbin "' + str(payload) + '"\n'
    source = directory / "call.s"
    source.write_text(driver)
    obj = source.with_suffix(".o")
    native.checked(["as", "-arch", "arm64", "-o", str(obj), str(source)])
    sdk = native.checked(["xcrun", "--sdk", "macosx", "--show-sdk-path"]).strip()
    executable = directory / "call"
    native.checked(["ld", "-arch", "arm64", "-o", str(executable), str(obj),
                    "-lSystem", "-syslibroot", sdk, "-e", "_main"])
    return subprocess.run([str(executable)], capture_output=True, timeout=10)


def run_x86_64(directory, output, code):
    payload = directory / "payload.bin"
    payload.write_bytes(code)
    log = directory / "qemu-exceptions.log"
    # Explicit device list, no host shares or network, no graphical/listening UI.
    command = [shutil.which("qemu-system-x86_64"), "-machine", "pc,accel=tcg",
               "-m", "16M", "-nodefaults", "-no-user-config", "-display", "none",
               "-monitor", "none", "-serial", "none", "-nic", "none", "-no-reboot",
               "-drive", f"file={output / 'codegen-boot.img'},format=raw,if=floppy,readonly=on",
               "-device", f"loader,file={payload},addr=0x100000,force-raw=on",
               "-debugcon", "stdio", "-global", "isa-debugcon.iobase=0xe9",
               "-device", "isa-debug-exit,iobase=0xf4,iosize=1", "-d", "int", "-D", str(log)]
    result = subprocess.run(command, capture_output=True, timeout=10)
    return result, log.read_text() if log.exists() else ""
