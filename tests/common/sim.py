"""Run source, generic or Sky130 cell simulations against an independent instruction trace."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import tempfile
HERE = Path(__file__).resolve().parent
from check_trace import assess
from isa import assemble, interpret

# The branch workload was calibrated on RTL; its held-out mode was frozen
# before first evaluation. Overlap is the teacher's exact 21-word probe.
CASES = {"seven": ("seven", 1, 1), "teacher": ("overlap", 12, 12),
         "branch": ("branch", 0, 3), "overlap": ("overlap", 0, 16),
         "rename": ("rename", 1, 3), "straight": ("straight", 1, 1),
         "branch_hold": ("branch", 1, 5), "overlap_hold": ("overlap", 1, 28),
         "rename_hold": ("rename", 0, 7)}


def compile_sim(source, exe, cells=None, trace=False, starter=False):
    if source.is_dir():
        files = sorted(source.glob("*.sv"))
    else:
        files = [source]
    cmd = ["iverilog", "-g2012", "-s", "bench", "-o", str(exe)]
    if cells is not None:
        cmd += ["-DFUNCTIONAL", str(cells/"sky130_hd_primitives.v"), str(cells/"sky130_hd.v")]
    if trace:
        cmd.append("-DOBSERVE_REGS")
    if starter:
        cmd.append("-DSTARTER_EVENT")
    proc = subprocess.run(cmd + [str(HERE/"bench.sv"), *map(str, files)], capture_output=True, text=True)
    if proc.returncode:
        raise ValueError(proc.stderr[-4000:])


def sample(exe, words, iw, dw, seed=None, period=10, wave=None):
    with tempfile.TemporaryDirectory() as temp:
        rom = Path(temp) / "program.hex"
        rom.write_text("".join(f"{w:08x}\n" for w in words))
        args = ["vvp", str(exe), f"+rom={rom}", f"+words={len(words)}", f"+iw={iw}", f"+dw={dw}",
                f"+half={period / 2}"]
        if seed and len(seed)>1:
            ram=Path(temp)/"memory.hex"
            ram.write_text("".join(f"@{address//4:x} {value:08x}\n" for address,value in sorted(seed.items())))
            args.append(f"+data={ram}")
        elif seed:
            (addr, data), = seed.items()
            args += [f"+seed_addr={addr}", f"+seed_value={data}"]
        if wave:
            args.append(f"+wave={wave}")
        proc = subprocess.run(args, check=True, text=True, capture_output=True, timeout=300)
    out = proc.stdout
    result = assess(out, interpret(words, seed))
    observations = [s for s in out.splitlines() if s.startswith(("RET ", "WR ", "END ", "REG ", "MEM ", "VIOL "))]
    # END also includes debug counters. For timing agreement require RET/WR clock edges and halt cycle.
    architectural = [s if not s.startswith("END ") else " ".join(s.split()[:3]) for s in observations]
    result["trace_sha256"] = hashlib.sha256("\n".join(architectural).encode()).hexdigest()
    result["redirect_delay"] = []
    red = None
    for line in out.splitlines():
        fields = line.split()
        if not fields:
            continue
        if fields[0] == "RED":
            red = int(fields[1]), fields[2]
        if fields[0] == "DIS" and red and fields[2] == red[1]:
            result["redirect_delay"].append(int(fields[1]) - red[0])
            red = None
        if fields[0] == "END":
            result["mispredicts"] = int(fields[4])
    return result, out


def cases():
    programs = assemble()
    return {name:(programs[section], iw, dw, {768:100} if section == "overlap" else {})
            for name,(section,iw,dw) in CASES.items()}


