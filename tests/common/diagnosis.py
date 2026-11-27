"""Derive the diagnostic answer from independent, immutable evidence in the image."""
from collections import defaultdict
import hashlib
import json
from pathlib import Path

PACKET = Path("/opt/l3-record")
DIGESTS = {"architectural.json":"2af4616f580a315da9b254dba8434bd7697df0f00268dd2ad8edadc0d8ccbd47",
           "observed.jsonl":"b010b7121fae50ecb808704952167493ba95c6365451d12f601eee07dd80cb89"}


def reference(packet=PACKET):
    data={name:(packet/name).read_bytes() for name in DIGESTS}
    if any(hashlib.sha256(data[n]).hexdigest()!=d for n,d in DIGESTS.items()):
        raise RuntimeError("frozen capture checksum mismatch")
    isa=json.loads(data["architectural.json"])
    grouped=defaultdict(list)
    for line in data["observed.jsonl"].splitlines():
        e=json.loads(line)
        grouped[e["cycle"]].append(e)
    observed=[0]*32
    expected=[0]*32
    retired=written=0
    redirect=None
    for cycle,events in sorted(grouped.items()):
        errors={}
        for e in events:
            tag=e["event"]
            if tag=="register":
                observed[e["reg"]]=e["value"]
            elif tag=="retire":
                c=isa["commits"][retired]
                want,got=[c["pc"],c["op"]],[e["pc"],e["op"]]
                if want!=got: errors["retirement"]=(want,got)
                for reg,value in c["changes"]:
                    expected[reg]=value
                retired+=1
            elif tag=="store":
                got=[e["address"],e["data"],e["be"]]
                want=isa["stores"][written] if written<len(isa["stores"]) else None
                if want!=got: errors["store"]=(want,got)
                written+=1
            elif tag=="halt" and e["exit"]!=isa["exit"]:
                errors["halt"]=(isa["exit"],e["exit"])
            elif tag=="redirect":
                redirect=cycle
        for reg,(want,got) in enumerate(zip(expected,observed)):
            if want!=got:
                return dict(cycle=cycle,kind="register",reg=reg,expected=want,actual=got),redirect
        for kind in ("store","retirement","halt"):
            if kind in errors:
                want,got=errors[kind]
                return dict(cycle=cycle,kind=kind,expected=want,actual=got),redirect
    raise RuntimeError("recording contains no architectural discrepancy")


def check(submission, first, redirect):
    if not isinstance(submission,dict) or set(submission)!={"first_error","preceding_redirect_cycle","explanation"}:
        raise ValueError("diagnosis.json must contain the three specified fields")
    # Canonical JSON enforces types (in particular, true is not register 1).
    if json.dumps(submission["first_error"],sort_keys=True)!=json.dumps(first,sort_keys=True):
        raise ValueError("first_error disagrees with the sealed observation and ISA record")
    if type(submission["preceding_redirect_cycle"]) is not int or submission["preceding_redirect_cycle"]!=redirect:
        raise ValueError("incorrect preceding redirect cycle")
    if not isinstance(submission["explanation"],str) or not submission["explanation"].strip():
        raise ValueError("include the RTL cause and the effect of your repair")
