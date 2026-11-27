"""Profile the public branch program using the fixed mapping, STA and activity flow."""
import argparse
import hashlib
import json
from pathlib import Path
import sys
import tempfile

HERE=Path(__file__).resolve().parent
APP=HERE.parent
sys.path.insert(0,str(APP))
from isa import assemble
from sim import compile_sim,sample
from synth import map_core
from physical import timing,energy

def rtl_digest(src):
    hasher=hashlib.sha256()
    for path in sorted(src.glob("*.sv")):
        hasher.update(path.read_text(encoding="utf-8").encode())
    return hasher.hexdigest()


def measure(src, out, kit, fast):
    out.mkdir(parents=True,exist_ok=True)
    words=assemble(HERE/"branch.S")["branch"]
    exe=out/"rtl.vvp"
    compile_sim(src,exe)
    rtl,_=sample(exe,words,0,3)
    if rtl["status"]!="PASS":
        raise RuntimeError(rtl["first_error"])
    base=dict(rtl_sha256=rtl_digest(src),cycles=rtl["cycles"],retired=rtl["retired"])
    if fast:
        return base
    mapped=out/"map"
    map_core(src,mapped,kit)
    net=mapped/"mapped.v"
    stat=json.loads((mapped/"stat.json").read_text())
    t=timing(out,net,kit/"sky130hd_tt.lib.gz",104)
    exe=out/"gate.vvp"
    compile_sim(net,exe,kit)
    wave=out/"branch.vcd"
    row,trace=sample(exe,words,0,3,period=104,wave=wave)
    if row["status"]!="PASS" or row["trace_sha256"]!=rtl["trace_sha256"]:
        raise RuntimeError("Public gate and RTL architectural traces differ.")
    m=energy(out,net,kit/"sky130hd_tt.lib.gz",104,"branch",wave,trace,rtl["cycles"])
    if not m["activity_eligible"]:
        raise RuntimeError(f"Insufficient activity coverage: {m['coverage']}")
    return dict(**base,area_um2=stat["area_um2"],slack_ns=t["slack_ns"],power_mW=1000*m["watts"],energy_nJ=m["energy_nJ"])

if __name__=="__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("stage",choices=["before","after","quick"])
    ap.add_argument("--rtl",type=Path,default=APP/"rtl")
    ap.add_argument("--out",type=Path,help="fresh directory for all intermediate reports (default temporary)")
    args=ap.parse_args()
    with tempfile.TemporaryDirectory() as scratch:
        result=measure(args.rtl.resolve(),(args.out or Path(scratch)).resolve(),Path("/opt/sky130hd"),args.stage=="quick")
    print(json.dumps(result,indent=2),flush=True)
    if args.stage!="quick":
        f=APP/"performance.json"
        report=json.loads(f.read_text()) if f.is_file() else {"workload":"branch"}
        report[args.stage]=result
        f.write_text(json.dumps(report,indent=2)+"\n")
