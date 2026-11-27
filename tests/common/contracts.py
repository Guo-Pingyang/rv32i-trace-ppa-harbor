"""Trust only port observations, compiled from a bounded submission with frozen dependencies."""
import hashlib
import json
import re
from pathlib import Path
from isa import interpret
from check_trace import hex_value

HERE=Path(__file__).resolve().parent
START=HERE/"starter-rtl"
EDITABLE={"rv32i5.sv","reorder_buffer.sv","rename_unit.sv"}
SYSTEM={"$signed","$unsigned","$clog2","$bits","$size","$left","$right","$high","$low","$countones","$onehot","$onehot0"}

def stage(rtl,dest):
    names={p.name for p in START.glob("*.sv")}
    if rtl.is_symlink() or not rtl.is_dir() or set(p.name for p in rtl.iterdir())!=names:
        raise ValueError("RTL source inventory mismatch")
    dest.mkdir()
    hasher=hashlib.sha256()
    for name in sorted(names):
        p=rtl/name
        if p.is_symlink() or not p.is_file() or p.stat().st_size>1_048_576:
            raise ValueError(f"invalid RTL file {name}")
        data=p.read_text(encoding="utf-8")
        if name not in EDITABLE and data!=(START/name).read_text(encoding="utf-8"):
            raise ValueError(f"immutable RTL modified: {name}")
        if name in EDITABLE:
            code=re.sub(r"//[^\n]*|/\*.*?\*/"," ",data,flags=re.S)
            for marker in re.finditer("#",code):
                before=re.search(r"(\w+)\s*$",code[:marker.start()])
                if (not before or before[1] in {"begin","end","always","initial","else"}
                        or not code[marker.end():].lstrip().startswith("(")):
                    raise ValueError(f"{name}: procedural delays are not synthesizable")
            if re.search(r"translate_(?:off|on)",data,re.I) or re.search(
                r'[`"\\]|\(\*(?!\s*\))|\b(?:initial|bind|force|release|extern|program|defparam|bench|tb_agent_rv32i5)\b',code
            ) or set(re.findall(r"\$[\w$]+",code))-SYSTEM:
                raise ValueError(f"{name}: expected self-contained synthesizable design source")
        hasher.update(data.encode())
        (dest/name).write_text(data)
    return hasher.hexdigest()

def json_file(path):
    if path.is_symlink() or not path.is_file() or path.stat().st_size>65536:
        raise ValueError(f"invalid or missing submission file {path.name}")
    return json.loads(path.read_text())

def first_arch_error(trace, program):
    words,_,_,seed=program
    states=[]
    retire,writes,_,_=interpret(words,seed,states)
    observed=[None]*32
    wanted=[0]*32
    ret=wr=0
    events={}
    for line in trace.splitlines():
        t=line.split()
        if t and t[0] in ("RET","WR","GCHANGE"):
            events.setdefault(int(t[1]),[]).append(t)
    for cycle,rows in sorted(events.items()):
        failures={}
        for t in rows:
            tag=t[0]
            if tag=="GCHANGE":
                observed[int(t[2])]=hex_value(t[3])
            else:
                actual=[hex_value(s) for s in t[2:]]
                if tag=="RET":
                    expected=list(retire[ret]) if ret<len(retire) else None
                    wanted=states[ret] if ret<len(states) else wanted
                    ret+=1
                else:
                    expected=list(writes[wr]) if wr<len(writes) else None
                    wr+=1
                if actual!=expected:
                    kind="retirement" if tag=="RET" else "store"
                    failures[kind]=dict(cycle=cycle,kind=kind,expected=expected,actual=actual)
        for reg,(a,b) in enumerate(zip(observed,wanted)):
            if a!=b:
                return dict(cycle=cycle,kind="register",reg=reg,expected=b,actual=a)
        if failures:
            return failures.get("store") or failures["retirement"]
    return None

