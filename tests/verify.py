"""Harbor's two steps call this independent verifier in a fresh, offline container."""
import argparse
import json
import math
import re
from pathlib import Path
import subprocess
import sys
import tempfile

COMMON=Path(__file__).resolve().parent/"common"
sys.path.insert(0,str(COMMON))
from contracts import START, first_arch_error, json_file, stage
from diagnosis import PACKET, reference, check as check_diagnosis
from sim import compile_sim, sample
from measure import measure
from synth import ABC, KIT_SHA256, YOSYS, map_core, sha
from physical import STA
from teacher_run import run as teacher
from workloads import SCORED, all_cases
from score import evaluate, validate_targets

def accept(row,trace,case,name):
    error=first_arch_error(trace,case)
    if error or row["status"]!="PASS":
        raise ValueError(f"{name}: {error or row['first_error']}")

def profile(digest,area,slack,row):
    return dict(rtl_sha256=digest,area_um2=area,slack_ns=slack,cycles=row["cycles"],
                retired=row["retired"],power_mW=1000*row["watts"],energy_nJ=row["energy_nJ"])

def report(data,truth):
    if data.get("workload")!="branch" or not isinstance(data.get("tradeoff"),str) or not data["tradeoff"].strip():
        raise ValueError("performance.json needs public branch measurements and a tradeoff statement")
    for phase in ("before","after"):
        stated=data[phase]
        for k,num in truth.items():
            val=stated[k]
            if k=="rtl_sha256":
                if not isinstance(val,str) or not re.fullmatch("[0-9a-f]{64}",val) or (phase=="after" and val!=num):
                    raise ValueError(f"invalid {phase} source hash")
            elif type(val) not in (float,int) or not math.isfinite(val) or (k!="slack_ns" and val<=0):
                raise ValueError(f"invalid {phase} {k}")
            elif phase=="after" and not math.isclose(val,num,abs_tol=.0005,rel_tol=.00002):
                raise ValueError(f"{phase} {k} differs from independent measurement")

def grade(step,app,out,kit,result,record):
    rtl=out/"rtl"
    digest=stage(app/"rtl",rtl)
    result["rtl_sha256"]=digest
    submitted=json_file(app/"diagnosis.json")
    check_diagnosis(submitted,*record)
    result["diagnosis"]=dict(first_error=record[0],preceding_redirect_cycle=record[1])
    gold={}
    exe=out/"rtl.vvp"
    compile_sim(rtl,exe,trace=True)
    cases=all_cases()
    for name,inputs in cases.items():
        row,trace=sample(exe,*inputs)
        accept(row,trace,inputs,name)
        gold[name]=row
    result["cases"]={k:dict(retired=r["retired"],cycles=r["cycles"],trace_sha256=r["trace_sha256"]) for k,r in gold.items()}
    result["teacher"]=teacher(rtl,out/"teacher")
    if not result["teacher"]["passed"]:raise ValueError(f"teacher regression: {result['teacher']['result']}")
    d=out/"mapping"
    map_core(rtl,d,kit)
    stats=json.loads((d/"stat.json").read_text())
    # Enforce the active design hierarchy, including instantiated frozen logic.
    hier=(d/"area.txt").read_text().split("=== design hierarchy ===")[-1].split("Number of wires:")[0]
    required={"alu","exec_unit","issue_queue","dcache","icache","fetch_stage","decode_stage",
              "load_store_unit","phy_regfile","branch_predictor","rename_unit","reorder_buffer"}
    instances={name:int(count) for name,count in re.findall(r"^\s+(\w+)\s+(\d+)\s*$",hier,re.M)}
    if any(instances.get(name)!=1 for name in required):
        raise ValueError(f"the mapped core must retain each required unit: {instances}")
    net=d/"mapped.v"
    compile_sim(net,exe,kit,trace=True)
    for name in ("seven","teacher","window_0_8_20","rename_hold"):
        row,trace=sample(exe,*cases[name])
        accept(row,trace,cases[name],f"gate {name}")
        if row["trace_sha256"]!=gold[name]["trace_sha256"]:raise ValueError(f"RTL/gate cycle mismatch {name}")
    names=["branch",*SCORED] if step=="ppa" else ["branch"]
    phys=measure(net,kit,out/"physical",names,gold,jobs=1)
    slack=phys["timing"]["slack_ns"]
    if step=="ppa" and slack<0:raise ValueError("negative setup slack at 104 ns")
    rows=phys["programs"]
    public=profile(digest,stats["area_um2"],slack,rows["branch"])
    result["measurements"]=dict(public=public,timing=phys["timing"],programs=rows)
    if step=="recovery":
        result.update(reward=1.,components={"architecture":1.})
        return
    payload=json_file(app/"performance.json")
    report(payload,public)
    result["reported_before"]=payload["before"]
    r,comp,details=evaluate(stats["area_um2"],gold|rows,json_file(COMMON/"targets.json"))
    result.update(reward=r,components=comp,program_scores=details)

def main():
    p=argparse.ArgumentParser()
    p.add_argument("step",choices=["recovery","ppa"])
    p.add_argument("--app",type=Path,default=Path("/app"))
    p.add_argument("--logs",type=Path,default=Path("/logs/verifier"))
    p.add_argument("--kit",type=Path,default=Path("/opt/sky130hd"))
    p.add_argument("--capture",type=Path,default=PACKET,help="Checksum-verified diagnosis records")
    a=p.parse_args()
    a.logs.mkdir(exist_ok=True,parents=True)
    result=dict(step=a.step,reward=0.,components={},measurements={},failure=None)
    # A broken image or library makes the trial invalid, rather than an agent failure.
    if {n:sha(a.kit/n) for n in KIT_SHA256} != KIT_SHA256:
        raise RuntimeError("missing or mismatched pinned kit")
    for cmd,want in ((["yosys","-V"],YOSYS),(["yosys-abc","-q","version"],ABC),
                     ([STA,"-version"],"3.1.0"),(["iverilog","-V"],"Icarus Verilog version 12.0"),
                     (["vvp","-V"],"Icarus Verilog runtime version 12.0")):
        actual=subprocess.check_output(cmd,stderr=subprocess.STDOUT,text=True).splitlines()[0].strip()
        if not actual.startswith(want):
            raise RuntimeError(f"unusable image tool {cmd[0]}: {actual}")
    if not (COMMON/"targets.json").is_file() or not (COMMON/"teacher/tb.sv").is_file():
        raise RuntimeError("verifier input missing")
    validate_targets(json_file(COMMON/"targets.json"))
    record=reference(a.capture)
    with tempfile.TemporaryDirectory() as preflight:
        probe=Path(preflight)/"starter.vvp"
        compile_sim(START,probe,trace=True,starter=True)
        seven=all_cases()["seven"]
        baseline,trace=sample(probe,*seven)
        if (baseline["status"],baseline["cycles"],baseline["exit"])!=("PASS",36,7) or first_arch_error(trace,seven):
            raise RuntimeError("trusted starter smoke or port monitor failed")
    try:
        with tempfile.TemporaryDirectory() as td:
            grade(a.step,a.app,Path(td),a.kit,result,record)
    except (ValueError,KeyError,TypeError,subprocess.TimeoutExpired,subprocess.CalledProcessError) as e:
        result["failure"]=f"{type(e).__name__}: {e}"
    (a.logs/"score.json").write_text(json.dumps(result,indent=2,allow_nan=False)+"\n")
    (a.logs/"reward.txt").write_text(f"{result['reward']:.12g}\n")
    print(result["step"],result["reward"],result["failure"])

if __name__=="__main__":main()

