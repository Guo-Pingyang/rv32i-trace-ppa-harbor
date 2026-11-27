"""Measure a mapped core, using reset-to-halt activity and the fixed 104 ns clock."""
from pathlib import Path
import argparse, json
from concurrent.futures import ThreadPoolExecutor
from sim import compile_sim, sample
from workloads import all_cases, SPLITS
from physical import energy, timing

def measure(net, cells, out, names, expected=None, jobs=1):
    out.mkdir(parents=True,exist_ok=True)
    exe=out/"gate.vvp"
    compile_sim(net,exe,cells)
    lib=cells/"sky130hd_tt.lib.gz"
    sta=timing(out,net,lib,104)
    cases=all_cases()
    def run(name):
        wave=out/(name+".vcd")
        row,log=sample(exe,*cases[name],period=104,wave=wave)
        if row["status"]!="PASS" or (expected and expected[name]["trace_sha256"]!=row["trace_sha256"]):
            raise ValueError(f"{name}: mapped trace mismatch: {row['first_error']}")
        metrics=energy(out,net,lib,104,name,wave,log,row["cycles"])
        wave.unlink()
        if not metrics["activity_eligible"]:
            raise ValueError(f"{name}: VCD activity incomplete: {metrics['coverage']}")
        row.update(metrics)
        print(name,row["cycles"],row["energy_nJ"],flush=True)
        return name,row
    with ThreadPoolExecutor(jobs) as pool:
        rows=dict(pool.map(run,names))
    return dict(timing=sta,programs=rows)

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ["mapped","cells","dest"]:p.add_argument(name,type=Path)
    p.add_argument("names",nargs="*",default=list(SPLITS))
    p.add_argument("--jobs",type=int,default=2)
    args=p.parse_args()
    result=measure(args.mapped.resolve(),args.cells.resolve(),args.dest.resolve(),args.names,jobs=args.jobs)
    (args.dest/"measured.json").write_text(json.dumps(result,indent=2)+"\n")

