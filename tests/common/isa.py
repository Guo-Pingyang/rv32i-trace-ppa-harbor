"""Small two-pass assembler and independent machine-word interpreter for programs.S."""
from pathlib import Path
import re

NOP = 0x13
MASK = 0xffffffff
INITIAL_WORD = 0xa5a5a5a5


def assemble(path=Path(__file__).with_name("programs.S")):
    sections = {}
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.partition("#")[0].strip()
        if not line:
            continue
        if line.startswith(".section .text."):
            body = sections.setdefault(line.split(".text.")[1], [])
        else:
            body.append(line)
    return {name: assemble_body(lines) for name, lines in sections.items()}


def assemble_body(lines):
    labels, insns = {}, []
    repeat = 1
    for line in lines:
        if ":" in line:
            label, line = line.split(":", 1)
            labels[label.strip()] = 4 * len(insns)
            line = line.strip()
        if line.startswith(".org"):
            target = int(line.split()[1], 0)
            assert target % 4 == 0 and target >= 4 * len(insns)
            insns.extend(["addi x0,x0,0"] * (target // 4 - len(insns)))
        elif line.startswith(".rept"):
            repeat = int(line.split()[1])
        elif line == ".endr":
            repeat = 1
        elif line:
            insns.extend([line] * repeat)
    return [encode(i * 4, text, labels) for i, text in enumerate(insns)]


def encode(pc, text, labels):
    op, *args = re.findall(r"[-\w]+", text)

    def reg(i):
        assert args[i].startswith("x")
        return int(args[i][1:])

    if op == "ecall":
        return 0x73
    if op == "add":
        return reg(2) << 20 | reg(1) << 15 | reg(0) << 7 | 0x33
    if op == "lui":
        return int(args[1], 0) << 12 | reg(0) << 7 | 0x37
    if op in ("addi", "andi"):
        return (int(args[2], 0) & 4095) << 20 | reg(1) << 15 | (7 if op == "andi" else 0) << 12 | reg(0) << 7 | 0x13
    if op in ("lw", "jalr"):
        return (int(args[1], 0) & 4095) << 20 | reg(2) << 15 | (2 if op == "lw" else 0) << 12 | reg(0) << 7 | (3 if op == "lw" else 0x67)
    if op == "sw":
        imm = int(args[1], 0) & 4095
        return (imm >> 5) << 25 | reg(0) << 20 | reg(2) << 15 | 2 << 12 | (imm & 31) << 7 | 0x23
    imm = labels[args[-1]] - pc
    if op == "jal":
        return ((imm >> 20 & 1) << 31 | (imm >> 1 & 1023) << 21 | (imm >> 11 & 1) << 20 |
                (imm >> 12 & 255) << 12 | reg(0) << 7 | 0x6f)
    funct = {"beq": 0, "bne": 1, "blt": 4}[op]
    return ((imm >> 12 & 1) << 31 | (imm >> 5 & 63) << 25 | reg(1) << 20 | reg(0) << 15 |
            funct << 12 | (imm >> 1 & 15) << 8 | (imm >> 11 & 1) << 7 | 0x63)


def signed(x, bits):
    return (x ^ (1 << (bits - 1))) - (1 << (bits - 1))


def interpret(words, initial_memory=None, commit_states=None):
    regs = [0] * 32
    mem, trace, writes = dict(initial_memory or {}), [], []
    pc = 0
    for _ in range(10000):
        assert pc % 4 == 0 and 0 <= pc // 4 < len(words)
        w = words[pc // 4]
        trace.append((pc, w))
        op, rd, f = w & 127, w >> 7 & 31, w >> 12 & 7
        a, b = regs[w >> 15 & 31], regs[w >> 20 & 31]
        ni = pc + 4
        imm = signed(w >> 20, 12)
        if w == 0x73:
            if commit_states is not None:
                commit_states.append(regs.copy())
            return trace, writes, regs, mem
        if op == 0x33 and f == 0 and w >> 25 == 0:
            regs[rd] = (a + b) & MASK
        elif op == 0x13 and f in (0, 7):
            regs[rd] = (a + imm if f == 0 else a & imm) & MASK
        elif op == 0x37:
            regs[rd] = w & 0xfffff000
        elif op == 3 and f == 2:
            addr = (a + imm) & MASK
            assert addr % 4 == 0
            regs[rd] = mem.get(addr, INITIAL_WORD)
        elif op == 0x23 and f == 2:
            addr = (a + signed((w >> 25 << 5) | rd, 12)) & MASK
            assert addr % 4 == 0
            writes.append((addr, b, 15))
            mem[addr] = b
        elif op == 0x63:
            offset = (w >> 31 << 12) | ((w >> 7 & 1) << 11) | ((w >> 25 & 63) << 5) | (w >> 8 & 15) << 1
            if {0: a == b, 1: a != b, 4: signed(a, 32) < signed(b, 32)}[f]:
                ni = pc + signed(offset, 13)
        elif op == 0x67 and f == 0:
            regs[rd], ni = ni, (a + imm) & 0xfffffffe
        elif op == 0x6f:
            offset = (w >> 31 << 20) | (w & 0xff000) | ((w >> 20 & 1) << 11) | (w >> 21 & 1023) << 1
            regs[rd], ni = ni, pc + signed(offset, 21)
        else:
            raise ValueError(f"unsupported instruction {w:08x} at {pc:08x}")
        regs[0], pc = 0, ni & MASK
        if commit_states is not None:
            commit_states.append(regs.copy())
    raise RuntimeError("ISA exceeded instruction limit")
