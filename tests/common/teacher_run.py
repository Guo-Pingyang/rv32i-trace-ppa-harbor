"""Run the repository's full L3 teacher testbench on each materialized RTL."""
import argparse
import json
from pathlib import Path
import subprocess

HERE=Path(__file__).resolve().parent

TB = HERE / "teacher/tb.sv"
GROUPS = {"base", "cache", "predictor", "ooo", "performance_correctness"}


def fields(line):
    return dict(item.split("=", 1) for item in line.split("|")[1:] if "=" in item)


def run(rtl, output):
    output.mkdir(exist_ok=True)
    combined = output / "combined.sv"
    combined.write_text("\n".join(path.read_text() for path in sorted(rtl.glob("*.sv"))))
    exe = output / "teacher.vvp"
    compile_cmd = ["iverilog", "-g2012", "-DRV32I_FEATURE_PORTS", "-I", str(TB.parent),
                   "-s", "tb_agent_rv32i5", "-o", str(exe), str(TB), str(combined)]
    with (output / "compile.log").open("w") as log:
        subprocess.run(compile_cmd, check=True, stdout=log, stderr=subprocess.STDOUT, timeout=90)
    with (output / "teacher.log").open("w") as log:
        proc = subprocess.run(["vvp", str(exe), "+expected_cpu_level=3"], stdout=log,
                              stderr=subprocess.STDOUT, timeout=240)
    groups, overlap, cap, result = {}, {}, {}, ""
    for line in (output / "teacher.log").read_text().splitlines():
        if line.startswith("AI_EDA_SUITE|"):
            data = fields(line)
            state = "SKIP" if data["skipped"] == "1" else ("PASS" if data["passed"] == "1" else "FAIL")
            groups[data["name"]] = {"status": state, "checks": int(data["checks"])}
        elif "|test=ooo_load_overlap_rename|" in line and "|event=test_end|" in line:
            overlap = dict(piece.split("=") for piece in fields(line)["detail"].split("_"))
        elif line.startswith("AI_EDA_CAPABILITY|"):
            cap = fields(line)
        elif line.startswith("LAB_RESULT:"):
            result = line
    passed = (proc.returncode == 0 and result.startswith("LAB_RESULT: PASS") and groups.keys() == GROUPS
              and all(row["status"] == "PASS" for row in groups.values())
              and cap.get("verified") == "3" and overlap.get("ok") == "1")
    return {"passed": passed, "suites": groups, "ooo_load_overlap_rename": overlap,
            "capability": cap, "result": result}


